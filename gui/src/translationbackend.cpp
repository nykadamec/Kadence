// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
// Robz Play - the Google and LLM translation engines. The offline engine is in
// translation_local.cpp; createTranslationBackend() picks between them.

#include "translationbackend.h"

#include <QCoreApplication>
#include <QDebug>
#include <QDir>
#include <QFileInfo>
#include <QJsonArray>
#include <QJsonDocument>
#include <QJsonObject>
#include <QLoggingCategory>
#include <QNetworkAccessManager>
#include <QNetworkReply>
#include <QNetworkRequest>
#include <QStandardPaths>
#include <QTimer>
#include <QUrl>
#include <QUrlQuery>

Q_LOGGING_CATEGORY(robzTranslateBackend, "robzplay.translate.backend", QtInfoMsg)

namespace {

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

class GoogleTranslateBackend : public TranslationBackend
{
public:
	explicit GoogleTranslateBackend(QNetworkAccessManager *network) : network_(network) {}

	QString id() const override { return QStringLiteral("google"); }
	QString name() const override { return QStringLiteral("Google Translate"); }
	bool available(QString *error) const override
	{
		Q_UNUSED(error)
		return network_ != nullptr;
	}

	// The free endpoint takes one text per request, so the batch is walked sequentially
	// here; GameTranslation still sees one call for the whole frame.
	void translate(const QStringList &texts, const QString &source, const QString &target,
		const QString &glossary, TranslationCallback callback) override
	{
		Q_UNUSED(glossary)
		texts_ = texts;
		source_ = source;
		target_ = target;
		results_.clear();
		callback_ = std::move(callback);
		requestNext();
	}

private:
	void requestNext()
	{
		if (results_.size() >= texts_.size())
		{
			TranslationOutcome outcome;
			outcome.results = results_;
			outcome.error = error_;
			outcome.rate_limited = rate_limited_;
			TranslationCallback callback = callback_;
			callback_ = nullptr;
			if (callback)
				callback(outcome);
			return;
		}

		QUrl url(QStringLiteral("https://translate.googleapis.com/translate_a/single"));
		QUrlQuery query;
		query.addQueryItem(QStringLiteral("client"), QStringLiteral("gtx"));
		query.addQueryItem(QStringLiteral("sl"), source_.isEmpty() ? QStringLiteral("auto") : source_);
		query.addQueryItem(QStringLiteral("tl"), target_);
		query.addQueryItem(QStringLiteral("dt"), QStringLiteral("t"));
		query.addQueryItem(QStringLiteral("q"), texts_.at(static_cast<int>(results_.size())));
		url.setQuery(query);

		QNetworkRequest request(url);
		request.setHeader(QNetworkRequest::UserAgentHeader, QStringLiteral("RobzPlay/1.0"));
		request.setAttribute(QNetworkRequest::RedirectPolicyAttribute, QNetworkRequest::NoLessSafeRedirectPolicy);

		QNetworkReply *reply = network_->get(request);
		QTimer::singleShot(8000, reply, [reply]() { reply->abort(); });
		connect(reply, &QNetworkReply::finished, this, [this, reply]() {
			const int http_status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
			QString translated;
			if (reply->error() == QNetworkReply::NoError && http_status >= 200 && http_status < 300)
				translated = parseGoogleReply(reply->readAll());
			else if (error_.isEmpty())
			{
				rate_limited_ = http_status == 429;
				error_ = reply->error() != QNetworkReply::NoError
					? reply->errorString()
					: (http_status == 429 ? QStringLiteral("Google Translate is rate limiting")
						: QStringLiteral("Google Translate returned nothing"));
			}
			reply->deleteLater();
			results_.append(translated);
			requestNext();
		});
	}

	QNetworkAccessManager *network_ = nullptr;
	QStringList texts_;
	QStringList results_;
	QString source_;
	QString target_;
	QString error_;
	bool rate_limited_ = false;
	TranslationCallback callback_;
};

class LlmTranslateBackend : public TranslationBackend
{
public:
	LlmTranslateBackend(QNetworkAccessManager *network, QString endpoint, QString model, QString api_key)
		: network_(network), endpoint_(std::move(endpoint)), model_(std::move(model)), api_key_(std::move(api_key))
	{
	}

	QString id() const override { return QStringLiteral("llm"); }
	QString name() const override { return model_.isEmpty() ? QStringLiteral("LLM") : QStringLiteral("LLM (%1)").arg(model_); }
	bool available(QString *error) const override
	{
		if (!network_)
		{
			if (error)
				*error = QStringLiteral("LLM translation needs the network manager");
			return false;
		}
		if (model_.isEmpty())
		{
			if (error)
				*error = QStringLiteral("LLM translation has no model name set");
			return false;
		}
		if (endpoint_.isEmpty())
		{
			if (error)
				*error = QStringLiteral("LLM translation has no endpoint set");
			return false;
		}
		return true;
	}

	void translate(const QStringList &texts, const QString &source, const QString &target,
		const QString &glossary, TranslationCallback callback) override
	{
		QJsonArray lines;
		for (const QString &text : texts)
			lines.append(text);
		const QJsonObject payload_in{ { QStringLiteral("lines"), lines } };

		QString prompt = QStringLiteral(
			"You translate video-game screen text. Reply with ONLY a JSON array of strings, "
			"the same length and order as the input array in the user message. "
			"Translate from %1 into %2. Keep names and UI terms consistent.")
			.arg(source.isEmpty() ? QStringLiteral("the detected language") : source, target);
		if (!glossary.trimmed().isEmpty())
			prompt += QStringLiteral(" Glossary/instructions: %1").arg(glossary.trimmed());

		const QJsonObject body{
			{ QStringLiteral("model"), model_ },
			{ QStringLiteral("temperature"), 0.2 },
			{ QStringLiteral("messages"), QJsonArray{
				QJsonObject{ { QStringLiteral("role"), QStringLiteral("system") }, { QStringLiteral("content"), prompt } },
				QJsonObject{ { QStringLiteral("role"), QStringLiteral("user") },
					{ QStringLiteral("content"), QString::fromUtf8(QJsonDocument(payload_in).toJson(QJsonDocument::Compact)) } },
			} },
		};

		QNetworkRequest request{QUrl(endpoint_)};
		request.setHeader(QNetworkRequest::ContentTypeHeader, QStringLiteral("application/json"));
		request.setRawHeader("Accept", "application/json");
		if (!api_key_.isEmpty())
			request.setRawHeader("Authorization", ("Bearer " + api_key_).toUtf8());

		QNetworkReply *reply = network_->post(request, QJsonDocument(body).toJson(QJsonDocument::Compact));
		QTimer::singleShot(20000, reply, [reply]() { reply->abort(); });
		connect(reply, &QNetworkReply::finished, this, [this, reply, count = texts.size(), callback]() mutable {
			TranslationOutcome outcome;
			const int http_status = reply->attribute(QNetworkRequest::HttpStatusCodeAttribute).toInt();
			const QByteArray data = reply->readAll();
			reply->deleteLater();

			if (reply->error() != QNetworkReply::NoError || http_status < 200 || http_status >= 300)
			{
				outcome.rate_limited = http_status == 429;
				outcome.error = reply->error() != QNetworkReply::NoError
					? reply->errorString()
					: QStringLiteral("LLM endpoint returned HTTP %1").arg(http_status);
				callback(outcome);
				return;
			}

			// choices[0].message.content is itself a JSON array of strings.
			QString content;
			const QJsonDocument document = QJsonDocument::fromJson(data);
			const QJsonArray choices = document.object().value(QStringLiteral("choices")).toArray();
			if (!choices.isEmpty())
				content = choices.at(0).toObject().value(QStringLiteral("message")).toObject()
					.value(QStringLiteral("content")).toString();

			const QJsonDocument lines_doc = QJsonDocument::fromJson(content.toUtf8());
			const QJsonArray lines = lines_doc.array();
			if (lines.isEmpty() || lines.size() != count)
			{
				outcome.error = QStringLiteral("LLM reply did not contain %1 translated lines").arg(count);
				callback(outcome);
				return;
			}
			for (const QJsonValue &line : lines)
				outcome.results.append(line.toString().trimmed());
			callback(outcome);
		});
	}

private:
	QNetworkAccessManager *network_ = nullptr;
	QString endpoint_;
	QString model_;
	QString api_key_;
};

} // namespace

QString translationModelRoot()
{
	return QStandardPaths::writableLocation(QStandardPaths::AppDataLocation) + QStringLiteral("/models/translation");
}

QString translationModelDir(const QString &pair)
{
	const QString dir = translationModelRoot() + QLatin1Char('/') + pair;
	// A pair counts as downloaded only with the full quantized encoder+decoder and the
	// shared vocabulary present, so a half finished download is never offered as usable
	// (same rule as the framegen models).
	const bool complete = QFileInfo::exists(dir + QStringLiteral("/encoder_model_quantized.onnx"))
		&& QFileInfo::exists(dir + QStringLiteral("/decoder_model_quantized.onnx"))
		&& QFileInfo::exists(dir + QStringLiteral("/vocab.json"));
	return complete ? dir : QString();
}

QStringList availableTranslationModels()
{
	QStringList names;
	const QDir root(translationModelRoot());
	const QStringList entries = root.entryList(QDir::Dirs | QDir::NoDotAndDotDot, QDir::Name);
	for (const QString &entry : entries)
	{
		if (!translationModelDir(entry).isEmpty())
			names.append(entry);
	}
	names.sort();
	return names;
}

TranslationBackend *createTranslationBackend(const QString &id, QNetworkAccessManager *network,
	const QString &llm_endpoint, const QString &llm_model, const QString &llm_api_key,
	const QString &local_model_dir, QObject *parent)
{
	if (id == QStringLiteral("llm"))
	{
		LlmTranslateBackend *backend = new LlmTranslateBackend(network, llm_endpoint, llm_model, llm_api_key);
		backend->setParent(parent);
		return backend;
	}
	if (id == QStringLiteral("local"))
	{
		// Implemented in translation_local.cpp; always returns an object, available()
		// reports whether this build and the downloaded model can actually run.
		TranslationBackend *backend = createLocalTranslationBackend(local_model_dir, parent);
		if (backend)
			return backend;
	}
	GoogleTranslateBackend *backend = new GoogleTranslateBackend(network);
	backend->setParent(parent);
	return backend;
}
