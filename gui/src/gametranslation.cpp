// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
// Robz Play - the frame to OCR to translation to overlay pipeline.

#include "gametranslation.h"

#include <QCoreApplication>
#include <QDebug>
#include <QImage>
#include <QJsonArray>
#include <QJsonDocument>
#include <QLoggingCategory>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QTimer>
#include <QUrlQuery>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <memory>
#include <vector>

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

QVector<OcrBox> filterBoxes(const QVector<OcrBox> &raw)
{
	QVector<OcrBox> boxes;
	QSet<QString> seen;
	for (OcrBox box : raw)
	{
		box.text = normalizedText(box.text);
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

// The free Google endpoint RST also starts with: no key, no account. The answer is a nest
// of arrays whose first element holds the translated segments.
QString parseGoogleReply(const QByteArray &data)
{
	const QJsonDocument document = QJsonDocument::fromJson(data);
	if (!document.isArray())
		return {};
	const QJsonArray root = document.array();
	if (root.isEmpty())
		return {};

	QString out;
	for (const QJsonValue &segment : root.at(0).toArray())
	{
		const QJsonArray parts = segment.toArray();
		if (!parts.isEmpty())
			out += parts.at(0).toString();
	}
	return out.trimmed();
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

void TranslationWorker::submit(AVFrame *frame)
{
	{
		QMutexLocker locker(&mutex_);
		if (pending_)
			av_frame_free(&pending_);
		pending_ = frame;
	}
	wake_.wakeOne();
}

void TranslationWorker::setLanguages(const QStringList &languages)
{
	QMutexLocker locker(&mutex_);
	languages_ = languages;
}

void TranslationWorker::submitImageFile(const QString &path)
{
	{
		QMutexLocker locker(&mutex_);
		pending_image_path_ = path;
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
		return;
	}
	stopping_.store(false, std::memory_order_release);

	QMutexLocker locker(&mutex_);
	if (pending_)
		av_frame_free(&pending_);
	pending_image_path_.clear();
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
	OcrBackend *backend = createOcrBackend();
	SwsContext *sws = nullptr;

	while (!stopping_.load(std::memory_order_acquire))
	{
		AVFrame *frame = nullptr;
		QString image_path;
		{
			QMutexLocker locker(&mutex_);
			if (!pending_ && pending_image_path_.isEmpty())
				wake_.wait(&mutex_, 40);
			frame = pending_;
			pending_ = nullptr;
			image_path = pending_image_path_;
			pending_image_path_.clear();
		}

		if (!image_path.isEmpty())
		{
			// A picture handed in for a test: the same reading as a frame, only loaded from
			// disk. This runs here so a big screenshot cannot stall the interface.
			TranslationResult result;
			result.test_image = true;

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
				result.boxes = backend->recognize(image, languages_, &error);
				result.error = error;
				fillBackgrounds(result.boxes, image);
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

		const QImage image = frameToImage(frame, &sws);
		av_frame_free(&frame);

		if (image.isNull())
			result.error = QStringLiteral("the frame could not be converted");
		else
		{
			QString error;
			result.boxes = backend->recognize(image, languages_, &error);
			result.error = error;
			fillBackgrounds(result.boxes, image);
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

	const QString test_image = qEnvironmentVariable("ROBZPLAY_TRANSLATE_TEST_IMAGE");
	if (!test_image.isEmpty())
	{
		qCInfo(robzTranslate) << "test picture:" << test_image;
		QTimer::singleShot(0, this, [this, test_image]() { translateImage(test_image); });
	}
}

GameTranslation::~GameTranslation()
{
	if (worker_)
	{
		worker_->stop();
		delete worker_;
		worker_ = nullptr;
	}
}

void GameTranslation::configure(const QString &target, const QString &source, int interval_ms)
{
	const QString new_target = target.isEmpty() ? QStringLiteral("cs") : target;
	const bool language_changed = new_target != target_ || source != source_;

	target_ = new_target;
	source_ = source;
	if (interval_ms > 0)
		interval_us_ = static_cast<qint64>(interval_ms) * 1000;

	if (!language_changed)
		return;
	qCInfo(robzTranslate).noquote() << QStringLiteral("translation settings: source=%1, target=%2, interval=%3 ms")
		.arg(source.isEmpty() ? QStringLiteral("auto") : source, target_).arg(interval_ms);

	// Translations already in the cache were made for the old pair of languages.
	cache_.clear();
	pending_texts_.clear();
	queued_texts_.clear();
	boxes_.clear();
	emit boxesChanged();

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
		std::unique_ptr<OcrBackend> backend(createOcrBackend());
		setStatus(QStringLiteral("%1 → %2").arg(backend->name(), target_));
	}
}

bool GameTranslation::available() const
{
	std::unique_ptr<OcrBackend> backend(createOcrBackend());
	QString error;
	return backend->available(&error);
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
		empty_passes_ = 0;
		emit boxesChanged();
		setStatus(QString());
		emit enabledChanged();
		return;
	}

	std::unique_ptr<OcrBackend> backend(createOcrBackend());
	QString error;
	if (!backend->available(&error))
	{
		setStatus(error);
		return;
	}

	enabled_.store(1, std::memory_order_release);
	startWorker();
	setStatus(QStringLiteral("%1 → %2").arg(backend->name(), target_));
	qCInfo(robzTranslate).noquote() << QStringLiteral("translation on: %1 -> %2, a frame every %3 ms")
		.arg(backend->name(), target_).arg(interval_us_ / 1000);
	emit enabledChanged();
}

void GameTranslation::startWorker()
{
	if (!worker_ || worker_->isRunning())
		return;
	last_submit_us_.store(0, std::memory_order_relaxed);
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
	worker_->submit(clone);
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

	QVector<OcrBox> boxes = filterBoxes(result.boxes);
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
		if (cache_.contains(box.text) || queued_texts_.contains(box.text))
			continue;
		queued_texts_.insert(box.text);
		pending_texts_.enqueue(box.text);
	}

	publishBoxes();
	requestNext();
	if (result.test_image)
		finishTestIfDone();
}

void GameTranslation::publishBoxes()
{
	QVariantList list;
	for (const OcrBox &box : last_boxes_)
	{
		const auto it = cache_.constFind(box.text);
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

void GameTranslation::requestNext()
{
	if (reply_ || pending_texts_.isEmpty())
		return;

	reply_text_ = pending_texts_.dequeue();

	QUrl url(QStringLiteral("https://translate.googleapis.com/translate_a/single"));
	QUrlQuery query;
	query.addQueryItem(QStringLiteral("client"), QStringLiteral("gtx"));
	query.addQueryItem(QStringLiteral("sl"), source_.isEmpty() ? QStringLiteral("auto") : source_);
	query.addQueryItem(QStringLiteral("tl"), target_);
	query.addQueryItem(QStringLiteral("dt"), QStringLiteral("t"));
	query.addQueryItem(QStringLiteral("q"), reply_text_);
	url.setQuery(query);

	QNetworkRequest request(url);
	request.setHeader(QNetworkRequest::UserAgentHeader, QStringLiteral("RobzPlay/1.0"));
	request.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::NoLessSafeRedirectPolicy);

	reply_ = network_->get(request);
	QNetworkReply *reply = reply_;
	QTimer::singleShot(8000, reply, [this, reply]() {
		if (reply_ == reply)
			reply->abort();
	});
	connect(reply, &QNetworkReply::finished, this, &GameTranslation::finishReply);
}

void GameTranslation::finishReply()
{
	QNetworkReply *reply = reply_;
	if (!reply)
		return;
	reply_ = nullptr;
	reply->deleteLater();

	const QString text = reply_text_;
	reply_text_.clear();
	const int http_status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();

	QString translated;
	if (reply->error() == QNetworkReply::NoError && http_status >= 200 && http_status < 300)
		translated = parseGoogleReply(reply->readAll());

	queued_texts_.remove(text);

	if (translated.isEmpty())
	{
		const QString reason = reply->error() != QNetworkReply::NoError
			? reply->errorString()
			: (http_status == 429
				? QStringLiteral("Google Translate is rate limiting")
				: QStringLiteral("Google Translate returned nothing"));
		setStatus(reason);
		backoff_ms_ = http_status == 429 ? 5000 : 1500;
		qCWarning(robzTranslate).noquote() << "translation failed:" << reason;
		QTimer::singleShot(backoff_ms_, this, &GameTranslation::requestNext);
		return;
	}

	if (cache_.size() >= 600)
		cache_.clear();
	cache_.insert(text, translated);
	qCInfo(robzTranslate).noquote() << QStringLiteral("\"%1\" -> \"%2\"").arg(text, translated);

	publishBoxes();
	requestNext();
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
	worker_->submitImageFile(path);
	setStatus(QStringLiteral("%1 → %2").arg(backend->name(), target_));
}

void GameTranslation::finishTestIfDone()
{
	if (!test_exit_ || !test_image_done_ || reply_ || !pending_texts_.isEmpty())
		return;
	test_image_done_ = false;
	qCInfo(robzTranslate) << "test picture done";
	QTimer::singleShot(200, QCoreApplication::instance(), &QCoreApplication::quit);
}

void GameTranslation::setStatus(const QString &status)
{
	if (status_ == status)
		return;
	status_ = status;
	emit statusChanged();
}
