// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
// Robz Play - the frame to OCR to translation to overlay pipeline.

#include "gametranslation.h"

#include <QCoreApplication>
#include <QDebug>
#include <QDir>
#include <QFile>
#include <QFileInfo>
#include <QImage>
#include <QJsonArray>
#include <QJsonDocument>
#include <QLoggingCategory>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QThreadPool>
#include <QRegularExpression>
#include <QTimer>
#include <QUrl>

#include <algorithm>
#include <chrono>

extern "C" {
#include <libavutil/frame.h>
#include <libswscale/swscale.h>
}

Q_LOGGING_CATEGORY(robzTranslate, "robzplay.translate", QtInfoMsg)

namespace {

qint64 monotonicUs()
{
	using namespace std::chrono;
	return duration_cast<microseconds>(steady_clock::now().time_since_epoch()).count();
}

QString normalizedText(const QString &text)
{
	QString out = text;
	out.replace(QLatin1Char('\n'), QLatin1Char(' '));
	out.replace(QLatin1Char('\t'), QLatin1Char(' '));
	return out.simplified();
}

// The stream is NV12 most of the time, sometimes 10 bit; either way sws knows how to make
// the RGB picture Vision and the colour sampling want. Frames wider than this are scaled
// down: the reading does not get better above it and the conversion gets slower.
QImage frameToImage(const AVFrame *frame, SwsContext **context)
{
	if (!frame || frame->width <= 0 || frame->height <= 0 || !frame->data[0])
		return {};

	constexpr int kMaxWidth = 1600;
	int width = frame->width;
	int height = frame->height;
	if (width > kMaxWidth)
	{
		height = qMax(1, height * kMaxWidth / width);
		width = kMaxWidth;
	}

	*context = sws_getCachedContext(*context, frame->width, frame->height,
		static_cast<AVPixelFormat>(frame->format), width, height, AV_PIX_FMT_RGB32,
		SWS_BILINEAR, nullptr, nullptr, nullptr);
	if (!*context)
		return {};

	QImage image(width, height, QImage::Format_RGB32);
	uint8_t *dst_data[4] = { image.bits(), nullptr, nullptr, nullptr };
	int dst_linesize[4] = { static_cast<int>(image.bytesPerLine()), 0, 0, 0 };
	sws_scale(*context, frame->data, frame->linesize, 0, frame->height, dst_data, dst_linesize);
	return image;
}

// The colour most of the box is made of: quantise to 4 bits a channel, take the fullest
// bucket and average what fell into it. That is the background the text sits on, not a
// blend of text and background, which is what lets the overlay make the original disappear.
QColor dominantColor(const QImage &image, const QRectF &normalized)
{
	const QRect rect = QRectF(normalized.x() * image.width(), normalized.y() * image.height(),
		normalized.width() * image.width(), normalized.height() * image.height())
		.toAlignedRect().intersected(image.rect());
	if (rect.isEmpty())
		return QColor(16, 16, 16);

	struct Bucket
	{
		int count = 0;
		qint64 red = 0;
		qint64 green = 0;
		qint64 blue = 0;
	};
	std::vector<Bucket> buckets(4096);

	const int step = rect.width() * rect.height() > 60000 ? 2 : 1;
	for (int y = rect.top(); y <= rect.bottom(); y += step)
	{
		const QRgb *line = reinterpret_cast<const QRgb *>(image.constScanLine(y));
		for (int x = rect.left(); x <= rect.right(); x += step)
		{
			const QRgb pixel = line[x];
			const int key = ((qRed(pixel) >> 4) << 8) | ((qGreen(pixel) >> 4) << 4) | (qBlue(pixel) >> 4);
			Bucket &bucket = buckets[static_cast<size_t>(key)];
			bucket.count++;
			bucket.red += qRed(pixel);
			bucket.green += qGreen(pixel);
			bucket.blue += qBlue(pixel);
		}
	}

	const Bucket *best = nullptr;
	for (const Bucket &bucket : buckets)
	{
		if (bucket.count > 0 && (!best || bucket.count > best->count))
			best = &bucket;
	}
	if (!best)
		return QColor(16, 16, 16);
	return QColor(static_cast<int>(best->red / best->count),
		static_cast<int>(best->green / best->count),
		static_cast<int>(best->blue / best->count));
}

void fillBackgrounds(QVector<OcrBox> &boxes, const QImage &image)
{
	for (OcrBox &box : boxes)
		box.background = dominantColor(image, box.rect);
}

// Reads only inside the region: cropping before OCR is both faster (less picture to read)
// and cleaner (no stray boxes from HUD corners the user did not ask about). A small margin
// around the region keeps a line sitting on its edge from being cut in half. Box
// coordinates are mapped back to the full frame, so the overlay does not change.
QVector<OcrBox> recognizeRegion(OcrBackend *backend, const QImage &image, const QStringList &languages,
	const QRectF &region, QString *error)
{
	const QRectF unit(0.0, 0.0, 1.0, 1.0);
	const QRectF expanded = region.intersected(unit).adjusted(-0.02, -0.02, 0.02, 0.02).intersected(unit);
	if (expanded == unit)
	{
		QVector<OcrBox> boxes = backend->recognize(image, languages, error);
		fillBackgrounds(boxes, image);
		return boxes;
	}

	const QRect pixels = QRectF(expanded.x() * image.width(), expanded.y() * image.height(),
		expanded.width() * image.width(), expanded.height() * image.height())
		.toAlignedRect().intersected(image.rect());
	if (pixels.isEmpty())
		return {};

	const QImage cropped = image.copy(pixels);
	QVector<OcrBox> boxes = backend->recognize(cropped, languages, error);
	// Backgrounds are sampled on the cropped picture while the boxes still use its coords.
	fillBackgrounds(boxes, cropped);
	for (OcrBox &box : boxes)
	{
		box.rect = QRectF(expanded.x() + box.rect.x() * expanded.width(),
			expanded.y() + box.rect.y() * expanded.height(),
			box.rect.width() * expanded.width(), box.rect.height() * expanded.height());
	}
	return boxes;
}

// Drops what is not worth a line on screen: single letters, specks of compression noise,
// readings the engine itself is not sure about and anything that covers the whole frame.
bool isWorthTranslating(const OcrBox &box)
{
	if (box.text.size() < 2)
		return false;
	if (box.confidence > 0.0f && box.confidence < 0.30f)
		return false;
	const qreal area = box.rect.width() * box.rect.height();
	if (box.rect.height() < 0.010 || area > 0.85)
		return false;
	return true;
}

QVector<OcrBox> filterBoxes(const QVector<OcrBox> &raw, const QRectF &region)
{
	QVector<OcrBox> boxes;
	QSet<QString> seen;
	const bool whole_frame = region == QRectF(0.0, 0.0, 1.0, 1.0);
	for (OcrBox box : raw)
	{
		box.text = normalizedText(box.text);
		// The crop already limits the reading; this keeps a box that straddles the border
		// (its centre outside) out, and guards the test-image path.
		if (!whole_frame && !region.contains(box.rect.center()))
			continue;
		if (!isWorthTranslating(box) || seen.contains(box.text))
			continue;
		seen.insert(box.text);
		boxes.append(box);
	}

	// top to bottom, then left to right, so the overlay does not shuffle between frames
	std::sort(boxes.begin(), boxes.end(), [](const OcrBox &a, const OcrBox &b) {
		if (qAbs(a.rect.y() - b.rect.y()) > 0.02)
			return a.rect.y() < b.rect.y();
		return a.rect.x() < b.rect.x();
	});
	if (boxes.size() > 12)
		boxes.resize(12);
	return boxes;
}

int luminance(const QColor &color)
{
	return (color.red() * 299 + color.green() * 587 + color.blue() * 114) / 1000;
}

// "x,y,w,h" normalised rectangle from ROBZPLAY_TRANSLATE_REGION; empty rect when unset/bad.
QRectF regionFromEnv()
{
	const QString value = qEnvironmentVariable("ROBZPLAY_TRANSLATE_REGION");
	if (value.isEmpty())
		return {};
	const QStringList parts = value.split(QLatin1Char(','));
	if (parts.size() != 4)
		return {};
	bool ok = false;
	const double x = parts.at(0).toDouble(&ok);
	const double y = ok ? parts.at(1).toDouble(&ok) : 0.0;
	const double w = ok ? parts.at(2).toDouble(&ok) : 0.0;
	const double h = ok ? parts.at(3).toDouble(&ok) : 0.0;
	if (!ok)
		return {};
	const QRectF rect(x, y, w, h);
	if (rect.width() < 0.02 || rect.height() < 0.02)
		return {};
	return rect.normalized().intersected(QRectF(0.0, 0.0, 1.0, 1.0));
}

} // namespace

TranslationWorker::TranslationWorker(QStringList languages, QObject *parent)
	: QThread(parent)
	, languages_(std::move(languages))
{
}

TranslationWorker::~TranslationWorker()
{
	stop();
}

void TranslationWorker::submit(AVFrame *frame, const QRectF &region)
{
	{
		QMutexLocker locker(&mutex_);
		if (pending_)
			av_frame_free(&pending_);
		pending_ = frame;
		pending_region_ = region;
	}
	wake_.wakeOne();
}

void TranslationWorker::setLanguages(const QStringList &languages)
{
	QMutexLocker locker(&mutex_);
	languages_ = languages;
}

void TranslationWorker::setOcrConfig(const QString &engine, const OcrVisionConfig &config)
{
	// Read by run() when the thread starts, so the caller stops the worker first; the lock
	// is only there for the restart, where the old thread and this write can overlap.
	QMutexLocker locker(&mutex_);
	ocr_engine_ = engine == QStringLiteral("vision") ? QStringLiteral("vision") : QStringLiteral("system");
	ocr_config_ = config;
}

void TranslationWorker::submitImageFile(const QString &path, const QRectF &region)
{
	{
		QMutexLocker locker(&mutex_);
		pending_image_path_ = path;
		pending_region_ = region;
	}
	wake_.wakeOne();
}

void TranslationWorker::stop()
{
	if (!isRunning())
		return;

	stopping_.store(true, std::memory_order_release);
	wake_.wakeOne();
	if (!wait(5000))
	{
		qCWarning(robzTranslate) << "the translation worker did not stop in time";
		// It is still inside a slow pass. Clearing the flag lets it carry on instead of
		// returning to a run() that exits at once and leaves the worker dead for good.
		stopping_.store(false, std::memory_order_release);
		return;
	}
	stopping_.store(false, std::memory_order_release);

	QMutexLocker locker(&mutex_);
	if (pending_)
		av_frame_free(&pending_);
	pending_image_path_.clear();
}

void TranslationWorker::resume()
{
	// A previous stop() may have been cut short while the thread was still running.
	stopping_.store(false, std::memory_order_release);
}

bool TranslationWorker::takeResult(TranslationResult &result)
{
	QMutexLocker locker(&mutex_);
	if (!has_result_)
		return false;
	result = result_;
	has_result_ = false;
	return true;
}

void TranslationWorker::run()
{
	// The system reader is quick and local; the vision reader is slower, needs the network
	// and reads fonts the system one gives up on. Which one, and where it lives, comes from
	// the settings through setOcrConfig() before the thread starts.
	OcrBackend *backend = createOcrBackend(ocr_engine_, ocr_config_);
	SwsContext *sws = nullptr;

	while (!stopping_.load(std::memory_order_acquire))
	{
		AVFrame *frame = nullptr;
		QString image_path;
		QRectF region(0.0, 0.0, 1.0, 1.0);
		{
			QMutexLocker locker(&mutex_);
			if (!pending_ && pending_image_path_.isEmpty())
				wake_.wait(&mutex_, 40);
			frame = pending_;
			pending_ = nullptr;
			image_path = pending_image_path_;
			pending_image_path_.clear();
			region = pending_region_;
		}

		if (!image_path.isEmpty())
		{
			// A picture handed in for a test: the same reading as a frame, only loaded from
			// disk. This runs here so a big screenshot cannot stall the interface.
			TranslationResult result;
			result.test_image = true;
			result.region = region;

			const QImage source_image(image_path);
			if (source_image.isNull())
				result.error = QStringLiteral("the picture %1 could not be read").arg(image_path);
			else
			{
				const QImage image = source_image.format() == QImage::Format_RGB32
					? source_image
					: source_image.convertToFormat(QImage::Format_RGB32);
				result.frame_width = image.width();
				result.frame_height = image.height();

				QString error;
				result.boxes = recognizeRegion(backend, image, languages_, region, &error);
				result.error = error;
			}

			{
				QMutexLocker locker(&mutex_);
				result_ = result;
				has_result_ = true;
			}
			emit resultReady();
			continue;
		}

		if (!frame)
			continue;

		TranslationResult result;
		result.frame_width = frame->width;
		result.frame_height = frame->height;
		result.region = region;

		const QImage image = frameToImage(frame, &sws);
		av_frame_free(&frame);

		if (image.isNull())
			result.error = QStringLiteral("the frame could not be converted");
		else
		{
			QString error;
			result.boxes = recognizeRegion(backend, image, languages_, region, &error);
			result.error = error;
		}

		{
			QMutexLocker locker(&mutex_);
			result_ = result;
			has_result_ = true;
		}
		emit resultReady();
	}

	if (sws)
		sws_freeContext(sws);
	delete backend;
}

GameTranslation::GameTranslation(QObject *parent)
	: QObject(parent)
{
	target_ = qEnvironmentVariable("ROBZPLAY_TRANSLATE_TARGET");
	if (target_.isEmpty())
		target_ = QStringLiteral("cs");
	source_ = qEnvironmentVariable("ROBZPLAY_TRANSLATE_SOURCE");

	const int interval = qEnvironmentVariableIntValue("ROBZPLAY_TRANSLATE_INTERVAL_MS");
	if (interval > 0)
		interval_us_ = static_cast<qint64>(interval) * 1000;

	test_exit_ = qEnvironmentVariableIntValue("ROBZPLAY_TRANSLATE_TEST_EXIT") == 1;

	network_ = new QNetworkAccessManager(this);

	QStringList languages;
	if (!source_.isEmpty())
		languages << source_;
	worker_ = new TranslationWorker(languages, this);
	connect(worker_, &TranslationWorker::resultReady, this, &GameTranslation::handleResult,
		Qt::QueuedConnection);

	rebuildBackend();

	const QString test_image = qEnvironmentVariable("ROBZPLAY_TRANSLATE_TEST_IMAGE");
	if (!test_image.isEmpty())
	{
		qCInfo(robzTranslate) << "test picture:" << test_image;
		QTimer::singleShot(0, this, [this, test_image]() { translateImage(test_image); });
	}
}

GameTranslation::~GameTranslation()
{
	cancelModelDownload();
	if (worker_)
	{
		worker_->stop();
		delete worker_;
		worker_ = nullptr;
	}
}

QString GameTranslation::localModelDirForPair() const
{
	const QString pair = QStringLiteral("%1-%2").arg(source_.isEmpty() ? QStringLiteral("en") : source_, target_);
	return translationModelDir(pair);
}

void GameTranslation::rebuildBackend()
{
	if (translation_in_flight_)
	{
		// The offline engine may still be running on a pool thread with this object;
		// detach instead of deleting under it (one-time leak, bounded by user switching).
		backend_->setParent(nullptr);
	}
	else
	{
		delete backend_;
	}
	backend_ = nullptr;

	TranslationBackend *chosen = createTranslationBackend(engine_, network_, llm_endpoint_, llm_model_,
		llm_api_key_, localModelDirForPair(), this);
	QString error;
	if (chosen->available(&error))
	{
		backend_ = chosen;
		return;
	}
	if (fallback_ && engine_ != QStringLiteral("google"))
	{
		qCWarning(robzTranslate).noquote() << "translation engine unavailable, using Google instead:" << error;
		delete chosen;
		backend_ = createTranslationBackend(QStringLiteral("google"), network_, llm_endpoint_, llm_model_,
			llm_api_key_, localModelDirForPair(), this);
		setStatus(QStringLiteral("%1 → %2 (Google Translate)").arg(error, target_));
		return;
	}
	backend_ = chosen;
	setStatus(error);
}

QString GameTranslation::cacheKey(const QString &text) const
{
	const QString engine_id = backend_ ? backend_->id() : engine_;
	const QString pair = QStringLiteral("%1-%2").arg(source_, target_);
	// The local engine additionally varies by model pair, which the pair above already says;
	// the LLM model name matters when the user switches models under the same endpoint.
	const QString extra = engine_id == QStringLiteral("llm") ? llm_model_ : QString();
	return QStringLiteral("%1|%2|%3|%4").arg(engine_id, pair, extra, text);
}

void GameTranslation::configure(const QString &target, const QString &source, int interval_ms,
	const QString &engine, bool fallback, const QString &llm_endpoint, const QString &llm_model,
	const QString &llm_api_key, const QString &glossary, const QRectF &region,
	const QString &model_base_url)
{
	const QString new_target = target.isEmpty() ? QStringLiteral("cs") : target;
	QString new_engine = engine.isEmpty() ? QStringLiteral("google") : engine;
	const QString env_engine = qEnvironmentVariable("ROBZPLAY_TRANSLATE_ENGINE");
	if (!env_engine.isEmpty())
		new_engine = env_engine;

	const QRectF env_region = regionFromEnv();
	const QRectF new_region = env_region.isEmpty()
		? region.normalized().intersected(QRectF(0.0, 0.0, 1.0, 1.0))
		: env_region;

	const bool translations_changed = new_target != target_ || source != source_ || new_engine != engine_
		|| llm_endpoint != llm_endpoint_ || llm_model != llm_model_ || llm_api_key != llm_api_key_
		|| glossary != glossary_;
	const bool region_changed = new_region != region_;

	target_ = new_target;
	source_ = source;
	engine_ = new_engine;
	fallback_ = fallback;
	llm_endpoint_ = llm_endpoint;
	llm_model_ = llm_model;
	llm_api_key_ = llm_api_key;
	glossary_ = glossary;
	model_base_url_ = model_base_url;
	region_ = new_region.width() < 0.02 || new_region.height() < 0.02
		? QRectF(0.0, 0.0, 1.0, 1.0)
		: new_region;
	if (interval_ms > 0)
		interval_us_ = static_cast<qint64>(interval_ms) * 1000;

	if (region_changed)
	{
		emit regionChanged();
		// Boxes from the old region may lie outside the new one; drop them like a language change.
		last_boxes_.clear();
		boxes_.clear();
		emit boxesChanged();
	}

	if (!translations_changed)
		return;
	qCInfo(robzTranslate).noquote() << QStringLiteral("translation settings: source=%1, target=%2, engine=%3, interval=%4 ms")
		.arg(source.isEmpty() ? QStringLiteral("auto") : source, target_, engine_).arg(interval_ms);

	// Translations already in the cache were made for the old pair of languages/engine.
	cache_.clear();
	line_failures_.clear();
	pending_texts_.clear();
	queued_texts_.clear();
	translation_in_flight_ = false;
	in_flight_texts_.clear();
	last_boxes_.clear();
	boxes_.clear();
	emit boxesChanged();

	rebuildBackend();

	const bool was_running = worker_ && worker_->isRunning();
	if (was_running)
		worker_->stop();
	QStringList languages;
	if (!source_.isEmpty())
		languages << source_;
	if (worker_)
		worker_->setLanguages(languages);
	if (was_running)
	{
		startWorker();
		if (backend_)
			setStatus(QStringLiteral("%1 → %2").arg(backend_->name(), target_));
	}
}

bool GameTranslation::available() const
{
	// The reader the settings chose: the platform one, or the vision model. Windows and
	// Linux only have the second.
	std::unique_ptr<OcrBackend> backend(createOcrBackend(ocr_engine_, ocr_config_));
	QString error;
	return backend->available(&error);
}

void GameTranslation::setOcrConfig(const QString &engine, const OcrVisionConfig &config)
{
	OcrVisionConfig new_config = config;
	new_config.endpoint = new_config.endpoint.trimmed();
	new_config.model = new_config.model.trimmed();
	new_config.min_interval_ms = qBound(1000, new_config.min_interval_ms, 15000);

	QString new_engine = engine == QStringLiteral("vision") ? QStringLiteral("vision") : QStringLiteral("system");

	// Trying it from a terminal: the environment wins, the same way the engine and the
	// region do, so the reader can be swapped without clicking through the settings.
	const QString env_engine = qEnvironmentVariable("ROBZPLAY_TRANSLATE_OCR");
	if (!env_engine.isEmpty())
		new_engine = env_engine == QStringLiteral("vision") ? QStringLiteral("vision") : QStringLiteral("system");
	const QString env_endpoint = qEnvironmentVariable("ROBZPLAY_TRANSLATE_OCR_ENDPOINT");
	if (!env_endpoint.isEmpty())
		new_config.endpoint = env_endpoint;
	const QString env_model = qEnvironmentVariable("ROBZPLAY_TRANSLATE_OCR_MODEL");
	if (!env_model.isEmpty())
		new_config.model = env_model;
	const QString env_key = qEnvironmentVariable("ROBZPLAY_TRANSLATE_OCR_KEY");
	if (!env_key.isEmpty())
		new_config.api_key = env_key;
	const int env_interval = qEnvironmentVariableIntValue("ROBZPLAY_TRANSLATE_OCR_INTERVAL_MS");
	if (env_interval > 0)
		new_config.min_interval_ms = qBound(500, env_interval, 60000);

	const bool changed = new_engine != ocr_engine_ || new_config.endpoint != ocr_config_.endpoint
		|| new_config.model != ocr_config_.model || new_config.api_key != ocr_config_.api_key
		|| new_config.min_interval_ms != ocr_config_.min_interval_ms;
	ocr_engine_ = new_engine;
	ocr_config_ = new_config;
	if (!changed)
		return;

	if (new_engine == QStringLiteral("vision"))
		qCInfo(robzTranslate).noquote() << QStringLiteral("text reader: vision model %1, one read every %2 ms")
			.arg(new_config.model).arg(new_config.min_interval_ms);
	else
		qCInfo(robzTranslate).noquote() << "text reader: the system one";
	emit availableChanged();

	// The reader is built when the worker thread starts, so it has to be restarted for a
	// new endpoint or model to take effect.
	if (worker_)
		worker_->setOcrConfig(ocr_engine_, ocr_config_);
	if (worker_ && worker_->isRunning())
	{
		worker_->stop();
		startWorker();
	}
}

void GameTranslation::setRegionEditing(bool editing)
{
	if (editing == region_editing_)
		return;
	region_editing_ = editing;
	emit regionEditingChanged();
}

void GameTranslation::setEnabled(bool enabled)
{
	if (enabled == this->enabled())
		return;

	if (!enabled)
	{
		enabled_.store(0, std::memory_order_release);
		if (worker_)
			worker_->stop();
		last_boxes_.clear();
		boxes_.clear();
		pending_texts_.clear();
		queued_texts_.clear();
		line_failures_.clear();
		translation_in_flight_ = false;
		in_flight_texts_.clear();
		empty_passes_ = 0;
		emit boxesChanged();
		setStatus(QString());
		emit enabledChanged();
		return;
	}

	std::unique_ptr<OcrBackend> backend(createOcrBackend(ocr_engine_, ocr_config_));
	QString error;
	if (!backend->available(&error))
	{
		setStatus(error);
		return;
	}

	enabled_.store(1, std::memory_order_release);
	startWorker();
	setStatus(QStringLiteral("%1 → %2").arg(backend_->name(), target_));
	qCInfo(robzTranslate).noquote() << QStringLiteral("translation on: %1 -> %2, a frame every %3 ms")
		.arg(backend_->name(), target_).arg(interval_us_ / 1000);
	emit enabledChanged();
}

void GameTranslation::startWorker()
{
	if (!worker_ || worker_->isRunning())
		return;
	last_submit_us_.store(0, std::memory_order_relaxed);
	worker_->resume();
	worker_->start();
}

void GameTranslation::submitFrame(const AVFrame *frame)
{
	if (!frame || enabled_.load(std::memory_order_relaxed) == 0)
		return;

	const qint64 now = monotonicUs();
	qint64 last = last_submit_us_.load(std::memory_order_relaxed);
	if (last != 0 && now - last < interval_us_)
		return;
	// only one thread may take the slot, otherwise a burst of frames would all get through
	if (!last_submit_us_.compare_exchange_strong(last, now))
		return;

	AVFrame *clone = av_frame_clone(frame);
	if (!clone)
		return;
	worker_->submit(clone, region_);
}

void GameTranslation::handleResult()
{
	TranslationResult result;
	if (!worker_ || !worker_->takeResult(result))
		return;

	if (!result.error.isEmpty())
	{
		setStatus(result.error);
		if (result.test_image)
		{
			qCWarning(robzTranslate) << "the test picture failed:" << result.error;
			test_image_done_ = true;
			finishTestIfDone();
		}
		return;
	}

	if (result.frame_width != frame_width_ || result.frame_height != frame_height_)
	{
		frame_width_ = result.frame_width;
		frame_height_ = result.frame_height;
		emit frameSizeChanged();
	}

	QVector<OcrBox> boxes = filterBoxes(result.boxes, result.region);
	if (boxes.isEmpty())
	{
		// the text left the screen; do not keep the last lines up forever
		if (++empty_passes_ >= 3 && !boxes_.isEmpty())
		{
			last_boxes_.clear();
			boxes_.clear();
			emit boxesChanged();
		}
	}
	else
		empty_passes_ = 0;

	last_boxes_ = boxes;

	if (result.test_image)
	{
		qCInfo(robzTranslate).noquote()
			<< QStringLiteral("read %1 lines from the test picture").arg(boxes.size());
		for (const OcrBox &box : boxes)
			qCInfo(robzTranslate).noquote() << QStringLiteral("  \"%1\" (%2%)")
				.arg(box.text).arg(static_cast<int>(box.confidence * 100.0f));
		test_image_done_ = true;
	}

	for (const OcrBox &box : boxes)
	{
		const QString key = cacheKey(box.text);
		if (cache_.contains(key) || queued_texts_.contains(key))
			continue;
		queued_texts_.insert(key);
		pending_texts_.enqueue(box.text);
	}

	publishBoxes();
	requestTranslations();
	if (result.test_image)
		finishTestIfDone();
}

void GameTranslation::publishBoxes()
{
	QVariantList list;
	for (const OcrBox &box : last_boxes_)
	{
		const auto it = cache_.constFind(cacheKey(box.text));
		if (it == cache_.constEnd() || it.value().isEmpty())
			continue;

		QVariantMap entry;
		entry.insert(QStringLiteral("text"), it.value());
		entry.insert(QStringLiteral("x"), box.rect.x());
		entry.insert(QStringLiteral("y"), box.rect.y());
		entry.insert(QStringLiteral("w"), box.rect.width());
		entry.insert(QStringLiteral("h"), box.rect.height());
		entry.insert(QStringLiteral("bg"), box.background.name(QColor::HexRgb));
		entry.insert(QStringLiteral("fg"),
			luminance(box.background) > 140 ? QStringLiteral("#121212") : QStringLiteral("#FFFFFF"));
		list.append(entry);
	}

	if (list == boxes_)
		return;
	boxes_ = list;
	emit boxesChanged();
}

void GameTranslation::requestTranslations()
{
	if (translation_in_flight_ || pending_texts_.isEmpty() || !backend_)
		return;

	QStringList texts;
	QStringList keys;
	while (!pending_texts_.isEmpty())
	{
		const QString text = pending_texts_.dequeue();
		texts.append(text);
		keys.append(cacheKey(text));
	}
	translation_in_flight_ = true;
	in_flight_texts_ = texts;
	const quint64 token = ++in_flight_token_;

	const QString source = source_;
	const QString target = target_;
	const QString glossary = glossary_;
	auto finish = [this, texts, keys](const TranslationOutcome &outcome) {
		finishTranslations(outcome, texts, keys);
	};
	// A backend that never calls back would otherwise leave the flag set and stop every
	// later request for the rest of the session.
	QTimer::singleShot(30000, this, [this, token]() {
		if (!translation_in_flight_ || in_flight_token_ != token)
			return;
		qCWarning(robzTranslate) << "the translation engine stopped responding";
		translation_in_flight_ = false;
		in_flight_texts_.clear();
		setStatus(QStringLiteral("the translation engine stopped responding"));
		QTimer::singleShot(backoff_ms_, this, &GameTranslation::requestTranslations);
	});
	if (backend_->id() == QStringLiteral("local"))
	{
		// Offline inference takes long enough that running it on the interface thread
		// would show during the stream; the network engines are already asynchronous.
		TranslationBackend *backend = backend_;
		QThreadPool::globalInstance()->start([backend, texts, source, target, glossary, finish, this]() {
			auto deliver = [this, finish](const TranslationOutcome &outcome) {
				QMetaObject::invokeMethod(this, [finish, outcome]() { finish(outcome); },
					Qt::QueuedConnection);
			};
			try
			{
				backend->translate(texts, source, target, glossary, deliver);
			}
			catch (const std::exception &exception)
			{
				TranslationOutcome outcome;
				outcome.error = QString::fromUtf8(exception.what());
				deliver(outcome);
			}
			catch (...)
			{
				TranslationOutcome outcome;
				outcome.error = QStringLiteral("the offline engine failed");
				deliver(outcome);
			}
		});
		return;
	}
	backend_->translate(texts, source, target, glossary, finish);
}

void GameTranslation::finishTranslations(const TranslationOutcome &outcome, const QStringList &texts,
	const QStringList &keys)
{
	translation_in_flight_ = false;
	in_flight_texts_.clear();
	for (const QString &key : keys)
		queued_texts_.remove(key);

	const bool any_result = std::any_of(outcome.results.cbegin(), outcome.results.cend(),
		[](const QString &result) { return !result.isEmpty(); });

	if (outcome.results.isEmpty() || !any_result)
	{
		const QString reason = outcome.error.isEmpty()
			? QStringLiteral("translation returned nothing")
			: outcome.error;
		setStatus(reason);
		backoff_ms_ = outcome.rate_limited ? 5000 : 1500;
		qCWarning(robzTranslate).noquote() << "translation failed:" << reason;
		// The next OCR pass re-queues the lines, as before; just pause the burst.
		QTimer::singleShot(backoff_ms_, this, &GameTranslation::requestTranslations);
		finishTestIfDone();
		return;
	}

	if (cache_.size() >= 600)
		cache_.clear();
	for (int i = 0; i < keys.size() && i < outcome.results.size(); ++i)
	{
		const QString &result = outcome.results.at(i);
		if (result.isEmpty())
		{
			// Three tries, then leave the line out. A phrase the engine cannot handle
			// must not keep the rest of the screen waiting for the whole session.
			const int failures = line_failures_.value(keys.at(i)) + 1;
			line_failures_.insert(keys.at(i), failures);
			if (failures >= 3)
			{
				cache_.insert(keys.at(i), QString());
				qCWarning(robzTranslate).noquote()
					<< QStringLiteral("gave up on a line: \"%1\"").arg(texts.at(i));
			}
			continue;
		}
		line_failures_.remove(keys.at(i));
		cache_.insert(keys.at(i), result);
		qCInfo(robzTranslate).noquote() << QStringLiteral("\"%1\" -> \"%2\"")
			.arg(texts.at(i), result);
	}

	publishBoxes();
	requestTranslations();
	finishTestIfDone();
}

void GameTranslation::translateImage(const QString &path)
{
	qCInfo(robzTranslate) << "translating picture" << path;

	std::unique_ptr<OcrBackend> backend(createOcrBackend());
	QString error;
	if (!backend->available(&error))
	{
		qCWarning(robzTranslate) << "no OCR:" << error;
		setStatus(error);
		return;
	}

	if (!enabled())
	{
		enabled_.store(1, std::memory_order_release);
		emit enabledChanged();
	}
	startWorker();
	if (!worker_)
		return;

	// Loading a 4K screenshot and reading it take long enough that the interface would
	// freeze; the worker does both and reports back the same way as for a stream frame.
	worker_->submitImageFile(path, region_);
	setStatus(QStringLiteral("%1 → %2").arg(backend_->name(), target_));
}

void GameTranslation::finishTestIfDone()
{
	if (!test_exit_ || !test_image_done_ || translation_in_flight_ || !pending_texts_.isEmpty())
		return;
	test_image_done_ = false;
	qCInfo(robzTranslate) << "test picture done";
	QTimer::singleShot(200, QCoreApplication::instance(), &QCoreApplication::quit);
}

void GameTranslation::downloadModel(const QString &pair)
{
	if (download_reply_)
		return;
	if (pair.trimmed().isEmpty())
	{
		setStatus(QStringLiteral("Choose a language pair to download"));
		return;
	}

	// The quantized Marian pair from the Xenova ONNX mirror of the Helsinki-NLP model:
	// ~110 MB in six files. With no custom base URL this is where "Download en-cs" gets
	// them from; a custom base URL is expected to hold the same file names under <pair>/.
	const QStringList file_names = {
		QStringLiteral("encoder_model_quantized.onnx"),
		QStringLiteral("decoder_model_quantized.onnx"),
		QStringLiteral("source.spm"),
		QStringLiteral("target.spm"),
		QStringLiteral("vocab.json"),
		QStringLiteral("generation_config.json"),
	};

	download_pair_ = pair;
	download_files_ = file_names;
	download_urls_.clear();
	const QString base = model_base_url_.trimmed().remove(QRegularExpression(QStringLiteral("/$")));
	if (!base.isEmpty())
	{
		for (const QString &file_name : file_names)
			download_urls_.append(base + QLatin1Char('/') + pair + QLatin1Char('/') + file_name);
	}
	else
	{
		const QString repo = QStringLiteral("https://huggingface.co/Xenova/opus-mt-%1/resolve/main").arg(pair);
		download_urls_ = {
			repo + QStringLiteral("/onnx/encoder_model_quantized.onnx"),
			repo + QStringLiteral("/onnx/decoder_model_quantized.onnx"),
			repo + QStringLiteral("/source.spm"),
			repo + QStringLiteral("/target.spm"),
			repo + QStringLiteral("/vocab.json"),
			repo + QStringLiteral("/generation_config.json"),
		};
	}
	download_total_ = download_files_.size();
	model_download_progress_ = 0;
	emit modelDownloadChanged();

	const QString dir = translationModelRoot() + QLatin1Char('/') + pair;
	QDir().mkpath(dir);
	startNextModelFile();
}

void GameTranslation::startNextModelFile()
{
	if (download_files_.isEmpty())
	{
		finishModelDownload(QString());
		return;
	}

	download_current_file_ = download_files_.takeFirst();
	const QString url_text = download_urls_.takeFirst();
	QNetworkRequest request{QUrl(url_text)};
	request.setHeader(QNetworkRequest::UserAgentHeader, QStringLiteral("RobzPlay/1.0"));
	request.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::NoLessSafeRedirectPolicy);

	const QString target_path = translationModelRoot() + QLatin1Char('/') + download_pair_
		+ QLatin1Char('/') + download_current_file_;
	QNetworkReply *reply = network_->get(request);
	download_reply_ = reply;

	QFile *file = new QFile(target_path, reply);
	if (!file->open(QIODevice::WriteOnly))
	{
		reply->abort();
		connect(reply, &QNetworkReply::finished, this, [this, reply, file]() {
			delete file;
			if (download_reply_ == reply)
				finishModelDownload(QStringLiteral("could not write the model file"));
		});
		return;
	}
	connect(reply, &QNetworkReply::readyRead, reply, [reply, file]() {
		file->write(reply->readAll());
	});
	connect(reply, &QNetworkReply::downloadProgress, this, [this](qint64 received, qint64 total) {
		if (total > 0)
		{
			const int done_files = download_total_ - download_files_.size() - 1;
			const int total_files = qMax(1, download_total_);
			model_download_progress_ = qBound(0, (done_files * 100 + static_cast<int>(received * 100 / total)) / total_files, 99);
			emit modelDownloadChanged();
		}
	});
	connect(reply, &QNetworkReply::finished, this, [this, reply, file, target_path]() {
		if (download_reply_ != reply)
		{
			delete file;
			return;
		}
		const bool ok = reply->error() == QNetworkReply::NoError && file->size() > 0;
		const QString error = reply->errorString();
		file->close();
		delete file;
		reply->deleteLater();
		download_reply_ = nullptr;
		if (!ok)
		{
			QFile::remove(target_path);
			finishModelDownload(QStringLiteral("model download failed: %1").arg(error));
			return;
		}
		startNextModelFile();
	});
}

void GameTranslation::finishModelDownload(const QString &error)
{
	download_pair_.clear();
	download_current_file_.clear();
	model_download_progress_ = error.isEmpty() ? 100 : -1;
	emit modelDownloadChanged();
	emit installedModelsChanged();
	if (error.isEmpty())
	{
		setStatus(QStringLiteral("Offline translation model installed"));
		if (engine_ == QStringLiteral("local"))
		{
			rebuildBackend();
			cache_.clear();
			emit boxesChanged();
		}
	}
	else
		setStatus(error);
}

void GameTranslation::cancelModelDownload()
{
	if (download_reply_)
		download_reply_->abort();
	download_files_.clear();
	download_urls_.clear();
	download_pair_.clear();
	model_download_progress_ = -1;
	emit modelDownloadChanged();
}

void GameTranslation::setStatus(const QString &status)
{
	if (status_ == status)
		return;
	status_ = status;
	emit statusChanged();
}
