// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
// Robz Play - the offline translation engine: a downloaded MarianMT model (ONNX) per
// language pair, run by ONNX Runtime with a SentencePiece tokenizer.
//
// Only built when the build found ONNX Runtime and SentencePiece
// (ROBZPLAY_ENABLE_LOCAL_TRANSLATE=ON); without them this file is the unavailable
// stand-in with the same interface, so GameTranslation can fall back to Google.

#include "translationbackend.h"

#include <QFileInfo>

namespace {

class UnavailableLocalBackend : public TranslationBackend
{
public:
	explicit UnavailableLocalBackend(QString reason) : reason_(std::move(reason)) {}

	QString id() const override { return QStringLiteral("local"); }
	QString name() const override { return QStringLiteral("Local model"); }
	bool available(QString *error) const override
	{
		if (error)
			*error = reason_;
		return false;
	}
	void translate(const QStringList &, const QString &, const QString &, const QString &,
		TranslationCallback callback) override
	{
		TranslationOutcome outcome;
		outcome.error = reason_;
		if (callback)
			callback(outcome);
	}

private:
	QString reason_;
};

} // namespace

#ifndef ROBZPLAY_HAVE_LOCAL_TRANSLATE

TranslationBackend *createLocalTranslationBackend(const QString &local_model_dir, QObject *parent)
{
	Q_UNUSED(parent)
	if (local_model_dir.isEmpty() || !QFileInfo::exists(local_model_dir + QStringLiteral("/model.onnx")))
	{
		return new UnavailableLocalBackend(
			QStringLiteral("No offline translation model downloaded for this language pair"));
	}
	return new UnavailableLocalBackend(
		QStringLiteral("This build has no ONNX Runtime, so the offline model cannot run (the free online engine is used instead)"));
}

#else // ROBZPLAY_HAVE_LOCAL_TRANSLATE

#include <QFile>
#include <QJsonDocument>
#include <QJsonObject>
#include <QMutex>
#include <array>
#include <memory>
#include <onnxruntime_cxx_api.h>
#include <sentencepiece_processor.h>
#include <vector>

namespace {

class LocalMarianBackend : public TranslationBackend
{
public:
	explicit LocalMarianBackend(QString model_dir) : model_dir_(std::move(model_dir)) {}

	QString id() const override { return QStringLiteral("local"); }
	QString name() const override { return QStringLiteral("Local model (%1)").arg(pair_); }

	bool available(QString *error) const override
	{
		QMutexLocker locker(&mutex_);
		if (ready_)
			return true;
		return loadLocked(error);
	}

	// Runs on the caller's thread; GameTranslation calls this from its worker side via
	// the thread pool so the interface never blocks on inference.
	void translate(const QStringList &texts, const QString &source, const QString &target,
		const QString &glossary, TranslationCallback callback) override
	{
		Q_UNUSED(glossary)
		QMutexLocker locker(&mutex_);
		TranslationOutcome outcome;
		QString error;
		if (!loadLocked(&error))
		{
			outcome.error = error;
			callback(outcome);
			return;
		}
		if (source.isEmpty() || source == target || pair_.isEmpty())
		{
			// Automatic source detection needs a language detector the offline engine
			// does not have; the caller falls back instead of guessing.
			outcome.error = QStringLiteral("The offline model needs an explicit source language");
			callback(outcome);
			return;
		}
		for (const QString &text : texts)
		{
			QString translated;
			if (!translateOne(text, &translated, &error))
			{
				outcome.error = error;
				callback(outcome);
				return;
			}
			outcome.results.append(translated);
		}
		callback(outcome);
	}

private:
	bool loadLocked(QString *error)
	{
		if (ready_)
			return true;
		const QString onnx_path = model_dir_ + QStringLiteral("/model.onnx");
		const QString sp_path = model_dir_ + QStringLiteral("/tokenizer.model");
		if (!QFileInfo::exists(onnx_path))
		{
			if (error)
				*error = QStringLiteral("No offline translation model downloaded for this language pair");
			return false;
		}
		if (!QFileInfo::exists(sp_path))
		{
			if (error)
				*error = QStringLiteral("The offline model is incomplete (tokenizer.model missing)");
			return false;
		}
		pair_ = model_dir_.section(QLatin1Char('/'), -1);
		if (sp_processor_->Load(sp_path.toStdString()) != util::OkStatus())
		{
			if (error)
				*error = QStringLiteral("The offline model tokenizer could not be loaded");
			return false;
		}
		// Token ids for the decoder prefix (pad start) and stopping (eos) come from the
		// model's config.json next to model.onnx; the exported Marian graphs take
		// input_ids + attention_mask + decoder_input_ids and return logits.
		QFile config(model_dir_ + QStringLiteral("/config.json"));
		if (config.open(QFile::ReadOnly))
		{
			const QJsonObject object = QJsonDocument::fromJson(config.readAll()).object();
			pad_id_ = object.value(QStringLiteral("pad_token_id")).toInt(pad_id_);
			eos_id_ = object.value(QStringLiteral("eos_token_id")).toInt(eos_id_);
		}
		try
		{
			session_ = std::make_unique<Ort::Session>(*env_, onnx_path.toStdWString().c_str(), Ort::SessionOptions());
		}
		catch (const Ort::Exception &exception)
		{
			if (error)
				*error = QStringLiteral("The offline model could not be loaded: %1").arg(exception.what());
			return false;
		}
		ready_ = true;
		return true;
	}

	bool translateOne(const QString &text, QString *translated, QString *error)
	{
		std::vector<int> ids;
		if (sp_processor_->Encode(text.toStdString(), &ids) != util::OkStatus() || ids.empty())
		{
			*translated = text;
			return true;
		}

		auto memory = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
		const std::vector<const char *> encoder_names{ "input_ids", "attention_mask" };
		const int64_t seq_len = static_cast<int64_t>(ids.size());
		std::vector<int64_t> input_ids(ids.begin(), ids.end());
		std::vector<int64_t> attention(static_cast<size_t>(seq_len), 1);
		Ort::Value input_value = Ort::Value::CreateTensor(memory, input_ids.data(), input_ids.size(),
			std::array<int64_t, 2>{ 1, seq_len });
		Ort::Value attention_value = Ort::Value::CreateTensor(memory, attention.data(), attention.size(),
			std::array<int64_t, 2>{ 1, seq_len });

		// Greedy decoding: feed the prefix back one token at a time until EOS or a cap.
		std::vector<int64_t> decoder{ pad_id_ };
		std::vector<int> generated;
		for (int step = 0; step < 128; ++step)
		{
			const std::vector<const char *> names{ "input_ids", "attention_mask", "decoder_input_ids" };
			Ort::Value decoder_value = Ort::Value::CreateTensor(memory, decoder.data(), decoder.size(),
				std::array<int64_t, 2>{ 1, static_cast<int64_t>(decoder.size()) });
			std::vector<Ort::Value> inputs;
			inputs.push_back(std::move(input_value));
			inputs.push_back(std::move(attention_value));
			inputs.push_back(std::move(decoder_value));
			std::vector<Ort::Value> outputs;
			try
			{
				outputs = session_->Run(Ort::RunOptions{ nullptr }, names.data(), inputs.data(), inputs.size(),
					std::array<const char *, 1>{ "logits" }.data(), 1);
			}
			catch (const Ort::Exception &exception)
			{
				*error = QStringLiteral("The offline model failed: %1").arg(exception.what());
				return false;
			}
			// The exported full graph drops non-logit outputs, and inputs are consumed, so
			// rebuild the encoder tensors for the next step from the stored copies.
			const float *logits = outputs.at(0).GetTensorData<float>();
			const auto shape = outputs.at(0).GetTensorTypeAndShapeInfo().GetShape();
			const int64_t vocab = shape.size() >= 3 ? shape.at(2) : 0;
			if (vocab <= 0)
			{
				*error = QStringLiteral("The offline model returned an unexpected shape");
				return false;
			}
			const float *last = logits + (static_cast<size_t>(decoder.size()) - 1) * static_cast<size_t>(vocab);
			int best = 0;
			for (int64_t i = 1; i < vocab; ++i)
			{
				if (last[i] > last[best])
					best = static_cast<int>(i);
			}
			if (best == eos_id_)
				break;
			generated.push_back(best);
			decoder.push_back(best);
			input_value = Ort::Value::CreateTensor(memory, input_ids.data(), input_ids.size(),
				std::array<int64_t, 2>{ 1, seq_len });
			attention_value = Ort::Value::CreateTensor(memory, attention.data(), attention.size(),
				std::array<int64_t, 2>{ 1, seq_len });
		}

		std::string text_out;
		sp_processor_->Decode(generated, &text_out);
		*translated = QString::fromUtf8(text_out.data(), static_cast<int>(text_out.size())).trimmed();
		return true;
	}

	QString model_dir_;
	QString pair_;
	int pad_id_ = 65000;
	int eos_id_ = 0;
	mutable QMutex mutex_;
	bool ready_ = false;
	std::unique_ptr<Ort::Env> env_{ std::make_unique<Ort::Env>(ORT_LOGGING_LEVEL_WARNING, "robzplay-translate") };
	std::unique_ptr<sentencepiece::SentencePieceProcessor> sp_processor_{
		std::make_unique<sentencepiece::SentencePieceProcessor>()
	};
	std::unique_ptr<Ort::Session> session_;
};

} // namespace

TranslationBackend *createLocalTranslationBackend(const QString &local_model_dir, QObject *parent)
{
	LocalMarianBackend *backend = new LocalMarianBackend(local_model_dir);
	backend->setParent(parent);
	return backend;
}

#endif // ROBZPLAY_HAVE_LOCAL_TRANSLATE
