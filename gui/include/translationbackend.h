// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
// Robz Play - translating the lines the OCR found.
//
// GameTranslation owns the cache and the overlay; this is only the part that turns text
// into other text. Mirrors OcrBackend: one class per engine, chosen by engine id.
//
//   google  the free Google endpoint (the original behaviour, kept as fallback)
//   local   a downloaded offline ONNX model per language pair (translation_local.cpp,
//           only when built with ONNX Runtime + SentencePiece)
//   llm     the user's OpenAI-compatible chat endpoint, one batch request per frame

#ifndef ROBZPLAY_TRANSLATIONBACKEND_H
#define ROBZPLAY_TRANSLATIONBACKEND_H

#include <QObject>
#include <QString>
#include <QStringList>

#include <functional>

class QNetworkAccessManager;

// One batch: every still-uncached line of one frame goes in together, so a network
// engine costs one round trip per frame instead of one per line. results lines up with
// texts; an empty entry means that line stayed untranslated. On failure error is set
// (rate_limited marks the 429 case so the caller can back off longer).
struct TranslationOutcome
{
	QStringList results;
	QString error;
	bool rate_limited = false;
};

using TranslationCallback = std::function<void(const TranslationOutcome &)>;

class TranslationBackend : public QObject
{
	Q_OBJECT

public:
	explicit TranslationBackend(QObject *parent = nullptr) : QObject(parent) {}
	~TranslationBackend() override = default;

	// Stable id used in the cache key and the settings ("google", "local", "llm").
	virtual QString id() const = 0;
	// What the user is shown in the status line.
	virtual QString name() const = 0;
	// False when this engine cannot run here (no model downloaded, no key, not built in);
	// the reason then goes into *error so GameTranslation can fall back and say why.
	virtual bool available(QString *error) const = 0;
	virtual void translate(const QStringList &texts, const QString &source, const QString &target,
		const QString &glossary, TranslationCallback callback) = 0;
};

// Creates the engine for the settings id. Never null for "google"; for the others ask
// available() and fall back when it says no.
TranslationBackend *createTranslationBackend(const QString &id, QNetworkAccessManager *network,
	const QString &llm_endpoint, const QString &llm_model, const QString &llm_api_key,
	const QString &local_model_dir, QObject *parent = nullptr);

// The offline engine (translation_local.cpp). Always returns an object; available()
// says whether this build has ONNX Runtime and the model dir holds a complete model.
TranslationBackend *createLocalTranslationBackend(const QString &local_model_dir, QObject *parent = nullptr);

// Downloaded offline models live here (AppDataLocation/models/translation/<src>-<tgt>/).
QString translationModelRoot();
// Language pairs with a complete downloaded model ("en-cs", ...), sorted.
QStringList availableTranslationModels();
// Directory of one pair's model, empty when it is not downloaded completely.
QString translationModelDir(const QString &pair);

#endif // ROBZPLAY_TRANSLATIONBACKEND_H
