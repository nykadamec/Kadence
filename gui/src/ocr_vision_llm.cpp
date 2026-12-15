// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
// Robz Play - reading the text of a stream frame with a vision model.
//
// Apple Vision (ocr_vision.mm) is quick, free and local, and on clean UI text it is hard to
// beat. It does give up on heavily stylised game fonts and on pictures that were drawn for
// a TV rather than a document. This reader sends the frame to a vision-language model over
// an OpenAI-compatible endpoint instead, which reads that kind of text far better - at the
// cost of latency, an internet connection and (on free tiers) a request budget.
//
// The free tiers count requests per minute, so a read is only started every few seconds;
// between reads the lines of the previous one are handed back, because the text on screen
// rarely changes faster than that and a blank overlay would blink.

#include "ocrbackend.h"

#include <QBuffer>
#include <QCoreApplication>
#include <QDateTime>
#include <QEventLoop>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLoggingCategory>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QSize>
#include <QStringList>
#include <QTimer>
#include <QUrl>
#include <QVector>

#include <memory>

Q_DECLARE_LOGGING_CATEGORY(robzTranslate)

namespace {

// A frame read every few seconds, so this only has to be longer than one request; a slow
// model that overruns it would otherwise block the worker for the rest of the session. It
// stays under the watchdog that restarts a stuck reader (30 s), so a hung request fails on
// its own terms instead of taking the worker down with it.
constexpr int kRequestTimeoutMs = 20000;
// Vision models shrink the picture to their own input size anyway; sending more than this
// only makes the upload slower.
constexpr int kMaxSide = 1280;
constexpr int kMaxTokens = 1600;
// More lines than the overlay ever draws (see filterBoxes); asking for less output keeps
// the reply short and the decode quick.
constexpr int kMaxLines = 30;

QString promptFor(const QStringList &languages)
{
	QString prompt = QStringLiteral(
		"You read the text off one frame of a video game. Reply with ONLY a JSON array and "
		"nothing else - no explanation, no markdown.\n"
		"Each item is {\"text\": \"<one line exactly as it appears>\", \"box\": [x0, y0, x1, y1]} "
		"where the box is normalised to the picture, 0..1, origin top left.\n"
		"One item per visual line of text, in reading order. Never join two lines into one item. "
		"Copy the characters you see: do not translate, do not correct spelling, do not describe. "
		"Menu labels, subtitles, numbers and button prompts all count. If there is no text at all, "
		"reply with [].");
	if (!languages.isEmpty())
		prompt += QStringLiteral("\nThe text on screen is mostly in %1.")
			.arg(languages.join(QStringLiteral(", ")));
	return prompt;
}

// The reply's content field: a plain string for most endpoints, an array of parts for a few.
QString contentText(const QJsonObject &message)
{
	const QJsonValue content = message.value(QStringLiteral("content"));
	if (content.isString())
		return content.toString();

	QString text;
	const QJsonArray parts = content.toArray();
	for (const QJsonValue &part : parts)
	{
		if (part.isString())
			text += part.toString();
		else
			text += part.toObject().value(QStringLiteral("text")).toString();
	}
	return text;
}

// Models like to wrap the array in a code fence or put a sentence in front of it; this
// takes the outermost [...] out of whatever came back.
QString jsonArrayOutOf(QString text)
{
	text = text.trimmed();
	const int begin = text.indexOf(QLatin1Char('['));
	const int end = text.lastIndexOf(QLatin1Char(']'));
	if (begin < 0 || end <= begin)
		return {};
	return text.mid(begin, end - begin + 1);
}

// Coordinates arrive as 0..1 (what was asked for), as the 0..1000 scale Gemini-style models
// grew up with, or as pixels. Anything above 1 that still fits in 1000 is read as 0..1000,
// which is wrong by a factor for a picture smaller than 1000 pixels wide - the box is then
// slightly off but still roughly over the text, which is all the overlay needs.
void normalizeScale(double *values, const QSize &size)
{
	const double largest = qMax(qMax(values[0], values[1]), qMax(values[2], values[3]));
	if (largest <= 1.02)
		return;
	const double divisor = largest <= 1000.0
		? 1000.0
		: qMax(size.width(), size.height());
	if (divisor <= 0.0)
		return;
	for (int i = 0; i < 4; ++i)
		values[i] /= divisor;
}

bool boxFromValue(const QJsonValue &value, const QSize &size, QRectF *rect)
{
	double values[4] = { 0.0, 0.0, 0.0, 0.0 };
	if (value.isArray())
	{
		const QJsonArray array = value.toArray();
		if (array.size() < 4)
			return false;
		for (int i = 0; i < 4; ++i)
			values[i] = array.at(i).toDouble();
	}
	else if (value.isObject())
	{
		const QJsonObject object = value.toObject();
		const auto number = [&object](const char *first, const char *second) {
			if (object.contains(QLatin1String(first)))
				return object.value(QLatin1String(first)).toDouble();
			return object.value(QLatin1String(second)).toDouble();
		};
		if (object.contains(QStringLiteral("x0")) || object.contains(QStringLiteral("left")))
		{
			// [x0, y0, x1, y1] as an object. Both namings turn up; either pair is read.
			values[0] = number("x0", "left");
			values[1] = number("y0", "top");
			values[2] = number("x1", "right");
			values[3] = number("y1", "bottom");
		}
		else
		{
			// {x, y, w, h} - the other shape people write boxes in.
			values[0] = number("x", "x");
			values[1] = number("y", "y");
			values[2] = values[0] + number("w", "width");
			values[3] = values[1] + number("h", "height");
		}
	}
	else
		return false;

	normalizeScale(values, size);
	const QRectF box = QRectF(QPointF(qMin(values[0], values[2]), qMin(values[1], values[3])),
		QPointF(qMax(values[0], values[2]), qMax(values[1], values[3])))
		.intersected(QRectF(0.0, 0.0, 1.0, 1.0));
	if (box.width() <= 0.002 || box.height() <= 0.002)
		return false;
	*rect = box;
	return true;
}

// One item may hold several lines (models do that when a block of text looks like one
// thing); each still has to be its own line, otherwise the overlay would draw a whole
// paragraph in the height of one row.
void appendItem(QVector<OcrBox> *boxes, const QString &text, const QRectF &rect, float confidence)
{
	const QStringList lines = text.split(QLatin1Char('\n'), Qt::SkipEmptyParts);
	if (lines.size() <= 1)
	{
		OcrBox box;
		box.text = text.simplified();
		box.rect = rect;
		box.confidence = confidence;
		if (box.text.size() >= 2)
			boxes->append(box);
		return;
	}

	const qreal step = rect.height() / lines.size();
	for (int i = 0; i < lines.size(); ++i)
	{
		OcrBox box;
		box.text = lines.at(i).simplified();
		box.rect = QRectF(rect.x(), rect.y() + step * i, rect.width(), step);
		box.confidence = confidence;
		if (box.text.size() >= 2)
			boxes->append(box);
	}
}

// No box at all: lay the lines out under each other across the picture. Approximate, but a
// line of translated text over the right area beats nothing on screen.
QRectF stackedRect(int index, int count)
{
	const qreal height = 0.8 / qMax(1, count);
	return QRectF(0.08, 0.1 + height * index, 0.84, height);
}

QVector<OcrBox> parseBoxes(const QByteArray &payload, const QSize &size, QString *error)
{
	QVector<OcrBox> boxes;
	QJsonParseError parse_error{};
	const QJsonDocument document = QJsonDocument::fromJson(payload, &parse_error);
	if (parse_error.error != QJsonParseError::NoError)
	{
		if (error)
			*error = QStringLiteral("the vision model did not answer with JSON: %1").arg(parse_error.errorString());
		return boxes;
	}

	const QJsonArray choices = document.object().value(QStringLiteral("choices")).toArray();
	if (choices.isEmpty())
	{
		// An OpenAI-compatible error body carries the reason in error.message.
		const QString reason = document.object().value(QStringLiteral("error")).toObject()
			.value(QStringLiteral("message")).toString();
		if (error)
			*error = reason.isEmpty()
				? QStringLiteral("the vision model returned no answer")
				: reason;
		return boxes;
	}

	const QString content = contentText(choices.at(0).toObject().value(QStringLiteral("message")).toObject());
	const QString json = jsonArrayOutOf(content);
	if (json.isEmpty())
	{
		// [] alone means "there is no text here", which is not an error.
		if (content.contains(QLatin1String("[]")))
			return boxes;
		if (error)
			*error = QStringLiteral("the vision model did not return a list of lines");
		return boxes;
	}

	QJsonParseError array_error{};
	const QJsonDocument array_document = QJsonDocument::fromJson(json.toUtf8(), &array_error);
	if (array_error.error != QJsonParseError::NoError)
	{
		if (error)
			*error = QStringLiteral("the vision model answered with broken JSON: %1").arg(array_error.errorString());
		return boxes;
	}

	const QJsonArray array = array_document.array();
	for (const QJsonValue &value : array)
	{
		QString text;
		QRectF rect;
		// A bare string is accepted too: some models drop the boxes when they run out of
		// output budget, and the text is still worth having.
		if (value.isString())
			text = value.toString();
		else
		{
			const QJsonObject object = value.toObject();
			text = object.value(QStringLiteral("text")).toString();
			if (text.isEmpty())
				text = object.value(QStringLiteral("line")).toString();
			const QJsonValue box = object.contains(QStringLiteral("box"))
				? object.value(QStringLiteral("box"))
				: object.value(QStringLiteral("bbox"));
			if (!boxFromValue(box, size, &rect))
				rect = QRectF();
		}

		text = text.trimmed();
		if (text.isEmpty())
			continue;
		// A box the model sketched itself is trusted more than one this code invented.
		if (rect.isValid())
			appendItem(&boxes, text, rect, 0.62f);
		else
			appendItem(&boxes, text, stackedRect(boxes.size(), qMax(1, array.size())), 0.40f);
	}

	if (boxes.size() > kMaxLines)
		boxes.resize(kMaxLines);
	return boxes;
}

} // namespace

namespace {

class VisionLlmOcrBackend : public OcrBackend
{
public:
	explicit VisionLlmOcrBackend(OcrVisionConfig config)
		: config_(std::move(config))
	{
	}

	QString name() const override
	{
		const QString model = config_.model.section(QLatin1Char('/'), -1);
		return model.isEmpty() ? QStringLiteral("Vision model")
			: QStringLiteral("Vision (%1)").arg(model);
	}

	bool available(QString *error) const override
	{
		if (config_.endpoint.trimmed().isEmpty())
		{
			if (error)
				*error = QStringLiteral("the vision reader has no endpoint set");
			return false;
		}
		if (config_.model.trimmed().isEmpty())
		{
			if (error)
				*error = QStringLiteral("the vision reader has no model set");
			return false;
		}
		return true;
	}

	QVector<OcrBox> recognize(const QImage &image, const QStringList &languages, QString *error) override
	{
		QVector<OcrBox> boxes;
		if (image.isNull())
		{
			if (error)
				*error = QStringLiteral("the picture is empty");
			return boxes;
		}

		// Free tiers are metered per minute; reading faster than that only earns 429s. The
		// lines of the last read are still on screen, so hand those back instead of
		// clearing the overlay four times a second.
		const qint64 now = QDateTime::currentMSecsSinceEpoch();
		if (last_request_ms_ != 0 && now - last_request_ms_ < config_.min_interval_ms)
		{
			if (!last_error_.isEmpty())
			{
				if (error)
					*error = last_error_;
				return {};
			}
			return last_boxes_;
		}

		// The upload is the slow part; a smaller picture uploads in a fraction of the time
		// and the model shrinks it to its own input size anyway.
		QImage picture = image;
		if (picture.width() > kMaxSide || picture.height() > kMaxSide)
			picture = picture.scaled(kMaxSide, kMaxSide, Qt::KeepAspectRatio, Qt::SmoothTransformation);

		QByteArray encoded;
		{
			QBuffer buffer(&encoded);
			buffer.open(QIODevice::WriteOnly);
			// JPEG at this quality is a tenth of the PNG and loses nothing the reader cares
			// about; a flat UI colour survives it easily.
			if (!picture.save(&buffer, "JPEG", 88))
			{
				if (error)
					*error = QStringLiteral("the frame could not be encoded for the vision model");
				return {};
			}
		}

		const QJsonObject body{
			{ QStringLiteral("model"), config_.model },
			{ QStringLiteral("temperature"), 0 },
			{ QStringLiteral("max_tokens"), kMaxTokens },
			{ QStringLiteral("messages"), QJsonArray{
				QJsonObject{ { QStringLiteral("role"), QStringLiteral("system") },
					{ QStringLiteral("content"), promptFor(languages) } },
				QJsonObject{ { QStringLiteral("role"), QStringLiteral("user") }, { QStringLiteral("content"),
					QJsonArray{
						QJsonObject{ { QStringLiteral("type"), QStringLiteral("text") },
							{ QStringLiteral("text"), QStringLiteral("Read every line of text in this picture.") } },
						QJsonObject{ { QStringLiteral("type"), QStringLiteral("image_url") },
							{ QStringLiteral("image_url"), QJsonObject{
								{ QStringLiteral("url"),
									QStringLiteral("data:image/jpeg;base64,")
										+ QString::fromLatin1(encoded.toBase64()) } } } },
					} } },
			} },
		};

		QNetworkRequest request{ QUrl(config_.endpoint) };
		request.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
		request.setRawHeader("Accept", "application/json");
		// Some gateways drop a request that looks like it came from a script.
		request.setHeader(QNetworkRequest::UserAgentHeader, QStringLiteral("RobzPlay/1.0"));
		request.setTransferTimeout(kRequestTimeoutMs + 5000);
		if (!config_.api_key.isEmpty())
			request.setRawHeader("Authorization", ("Bearer " + config_.api_key).toUtf8());

		QNetworkReply *reply = network()->post(request, QJsonDocument(body).toJson(QJsonDocument::Compact));
		if (!reply)
		{
			if (error)
				*error = QStringLiteral("the vision request could not be sent");
			return {};
		}

		// This runs on the OCR worker thread, so waiting for the answer stalls nothing the
		// user is looking at.
		QEventLoop loop;
		bool timed_out = false;
		QTimer timer;
		timer.setSingleShot(true);
		QObject::connect(reply, &QNetworkReply::finished, &loop, &QEventLoop::quit);
		QObject::connect(&timer, &QTimer::timeout, &loop, [&]() {
			timed_out = true;
			reply->abort();
		});
		timer.start(kRequestTimeoutMs);
		loop.exec();
		timer.stop();

		const int status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
		const QByteArray payload = reply->readAll();
		const QNetworkReply::NetworkError reply_error = reply->error();
		const QString reply_message = reply->errorString();
		reply->deleteLater();
		// No event loop runs in this thread between requests, so the deferred delete has to
		// be flushed by hand or every read would leak its reply.
		QCoreApplication::sendPostedEvents(nullptr, QEvent::DeferredDelete);

		last_request_ms_ = now;

		QString failure;
		if (timed_out)
			failure = QStringLiteral("the vision model did not answer in time");
		else if (status == 401 || status == 403)
			failure = QStringLiteral("the vision model rejected the API key");
		else if (status == 402)
			failure = QStringLiteral("the vision model needs credit on this key");
		else if (status == 429)
			failure = QStringLiteral("the vision model is rate limited, reading again shortly");
		else if (status < 200 || status >= 300 || reply_error != QNetworkReply::NoError)
		{
			const QJsonDocument document = QJsonDocument::fromJson(payload);
			QString reason = document.object().value(QStringLiteral("error")).toObject()
				.value(QStringLiteral("message")).toString();
			if (reason.isEmpty())
				reason = document.object().value(QStringLiteral("error")).toString();
			if (reason.isEmpty())
				reason = reply_error != QNetworkReply::NoError ? reply_message
					: QString::fromUtf8(payload.left(160));
			failure = QStringLiteral("the vision model failed (%1): %2")
				.arg(status > 0 ? QString::number(status) : QStringLiteral("no answer"), reason.simplified());
		}

		if (!failure.isEmpty())
		{
			last_error_ = failure;
			last_boxes_.clear();
			qCWarning(robzTranslate).noquote() << "vision reader:" << failure;
			if (error)
				*error = failure;
			return {};
		}

		last_error_.clear();
		boxes = parseBoxes(payload, picture.size(), error);
		if (boxes.isEmpty() && (error == nullptr || error->isEmpty()))
			last_boxes_.clear();
		else
			last_boxes_ = boxes;
		return boxes;
	}

private:
	// Created on the worker thread the first time it is needed: a QNetworkAccessManager has
	// to live in the thread that uses it, and this object is only ever used from one.
	QNetworkAccessManager *network()
	{
		if (!network_)
			network_ = std::make_unique<QNetworkAccessManager>();
		return network_.get();
	}

	OcrVisionConfig config_;
	std::unique_ptr<QNetworkAccessManager> network_;
	qint64 last_request_ms_ = 0;
	QVector<OcrBox> last_boxes_;
	QString last_error_;
};

} // namespace

OcrBackend *createOcrBackend(const QString &engine, const OcrVisionConfig &config)
{
	if (engine == QStringLiteral("vision"))
		return new VisionLlmOcrBackend(config);
	return createOcrBackend();
}
