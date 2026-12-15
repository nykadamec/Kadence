// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
// Robz Play - the offline translation engine: a quantized MarianMT pair (the Xenova
// ONNX mirror of the Helsinki-NLP opus-mt models), run by ONNX Runtime.
//
// Only built when the build found ONNX Runtime and SentencePiece
// (ROBZPLAY_ENABLE_LOCAL_TRANSLATE=ON); without them this file is the unavailable
// stand-in with the same interface, so GameTranslation can fall back to Google.
//
// The model directory holds encoder_model_quantized.onnx, decoder_model_quantized.onnx,
// source.spm, target.spm, vocab.json and generation_config.json (see downloadModel()).
// Marian token ids come from the shared vocab.json, not from the SentencePiece piece
// indexes: the .spm files only decide how text is split into pieces.

#include "translationbackend.h"

#include <QFileInfo>
#include <QRegularExpression>

#include <atomic>

namespace {

bool modelComplete(const QString &dir)
{
	return QFileInfo::exists(dir + QStringLiteral("/encoder_model_quantized.onnx"))
		&& QFileInfo::exists(dir + QStringLiteral("/decoder_model_quantized.onnx"))
		&& QFileInfo::exists(dir + QStringLiteral("/vocab.json"));
}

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
	if (local_model_dir.isEmpty() || !modelComplete(local_model_dir))
	{
		return new UnavailableLocalBackend(
			QStringLiteral("No offline translation model downloaded for this language pair"));
	}
	return new UnavailableLocalBackend(
		QStringLiteral("This build has no ONNX Runtime, so the offline model cannot run (the free online engine is used instead)"));
}

#else // ROBZPLAY_HAVE_LOCAL_TRANSLATE

#include <QFile>
#include <QHash>
#include <QJsonDocument>
#include <QJsonObject>
#include <QMutex>
#include <QVector>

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
		if (ready_.load(std::memory_order_acquire))
			return true;
		// The interface thread asks this while a pool thread may be running inference.
		// Blocking there would freeze the window for the length of a translation, so a
		// busy model counts as available: it is loading or already working.
		if (!mutex_.tryLock())
			return true;
		const bool ok = loadLocked(error);
		mutex_.unlock();
		return ok;
	}

	// GameTranslation calls this on a pool thread, so inference never blocks the interface.
	void translate(const QStringList &texts, const QString &source, const QString &target,
		const QString &glossary, TranslationCallback callback) override
	{
		Q_UNUSED(glossary)
		TranslationOutcome outcome;
		QString failure;
		{
			QMutexLocker locker(&mutex_);
			QString error;
			if (!loadLocked(&error))
				failure = error;
			else if (source.isEmpty() || source == target || pair_.isEmpty())
			{
				// Automatic source detection needs a language detector the offline engine
				// does not have; the caller falls back instead of guessing.
				failure = QStringLiteral("The offline model needs an explicit source language");
			}
			else
			{
				// One unusable line must not take the whole screen with it: a line that
				// fails is left empty and the rest still get their translation.
				for (const QString &text : texts)
				{
					QString translated;
					QString line_error;
					if (translateLine(text, &translated, &line_error) && !translated.isEmpty())
						outcome.results.append(translated);
					else
					{
						outcome.results.append(QString());
						if (outcome.error.isEmpty())
							outcome.error = line_error.isEmpty()
								? QStringLiteral("The offline model returned nothing")
								: line_error;
					}
				}
			}
		}
		if (!failure.isEmpty())
		{
			outcome.results.clear();
			outcome.error = failure;
		}
		if (callback)
			callback(outcome);
	}

private:
	bool loadLocked(QString *error) const
	{
		if (ready_)
			return true;
		if (!modelComplete(model_dir_))
		{
			if (error)
				*error = QStringLiteral("No offline translation model downloaded for this language pair");
			return false;
		}
		pair_ = model_dir_.section(QLatin1Char('/'), -1);

		QFile vocab_file(model_dir_ + QStringLiteral("/vocab.json"));
		if (!vocab_file.open(QFile::ReadOnly))
		{
			if (error)
				*error = QStringLiteral("The offline model vocabulary could not be read");
			return false;
		}
		const QJsonObject vocab = QJsonDocument::fromJson(vocab_file.readAll()).object();
		vocab_to_id_.reserve(vocab.size());
		for (auto it = vocab.begin(); it != vocab.end(); ++it)
			vocab_to_id_.insert(it.key(), it.value().toInt());
		id_to_vocab_.resize(vocab.size());
		for (auto it = vocab_to_id_.constBegin(); it != vocab_to_id_.constEnd(); ++it)
		{
			if (it.value() >= 0 && it.value() < id_to_vocab_.size())
				id_to_vocab_[it.value()] = it.key();
		}
		eos_id_ = vocab_to_id_.value(QStringLiteral("</s>"), 0);
		pad_id_ = vocab_to_id_.value(QStringLiteral("<pad>"), eos_id_);

		QFile config(model_dir_ + QStringLiteral("/generation_config.json"));
		if (config.open(QFile::ReadOnly))
		{
			const QJsonObject object = QJsonDocument::fromJson(config.readAll()).object();
			pad_id_ = object.value(QStringLiteral("pad_token_id")).toInt(pad_id_);
			eos_id_ = object.value(QStringLiteral("eos_token_id")).toInt(eos_id_);
		}

		if (!source_spm_->Load((model_dir_ + QStringLiteral("/source.spm")).toStdString()).ok()
			|| !target_spm_->Load((model_dir_ + QStringLiteral("/target.spm")).toStdString()).ok())
		{
			if (error)
				*error = QStringLiteral("The offline model tokenizers could not be loaded");
			return false;
		}

		try
		{
			const std::string encoder_path = (model_dir_ + QStringLiteral("/encoder_model_quantized.onnx")).toStdString();
			const std::string decoder_path = (model_dir_ + QStringLiteral("/decoder_model_quantized.onnx")).toStdString();
			encoder_ = std::make_unique<Ort::Session>(*env_, encoder_path.c_str(), Ort::SessionOptions());
			decoder_ = std::make_unique<Ort::Session>(*env_, decoder_path.c_str(), Ort::SessionOptions());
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

	// SentencePiece decides the pieces, vocab.json decides the ids; EOS closes the source,
	// the way the Marian tokenizer's build_inputs_with_special_tokens does.
	std::vector<int64_t> encode(const QString &text) const
	{
		const std::vector<std::string> pieces = source_spm_->EncodeAsPieces(text.toStdString());
		std::vector<int64_t> ids;
		const int unk_id = vocab_to_id_.value(QStringLiteral("<unk>"), eos_id_);
		for (const std::string &piece : pieces)
			ids.push_back(vocab_to_id_.value(QString::fromUtf8(piece.data(), static_cast<int>(piece.size())), unk_id));
		ids.push_back(eos_id_);
		return ids;
	}

	QString decode(const std::vector<int> &generated) const
	{
		std::vector<std::string> pieces;
		for (int id : generated)
		{
			if (id >= 0 && id < id_to_vocab_.size())
				pieces.push_back(id_to_vocab_.at(static_cast<size_t>(id)).toStdString());
		}
		std::string text;
		if (!target_spm_->Decode(pieces, &text).ok())
			return {};
		return QString::fromUtf8(text.data(), static_cast<int>(text.size())).trimmed();
	}

	// The exported graph has a fixed 512 position table, so a longer source makes the
	// encoder fail outright ("512 by 513"). Long lines are translated in chunks instead.
	static constexpr int kMaxSourcePieces = 448;

	QStringList splitForModel(const QString &text) const
	{
		if (static_cast<int>(encode(text).size()) <= kMaxSourcePieces)
			return QStringList{ text };

		QStringList chunks;
		QString current;
		const QStringList sentences = text.split(
			QRegularExpression(QStringLiteral("(?<=[.!?…])\\s+")), Qt::SkipEmptyParts);
		for (const QString &sentence : sentences)
		{
			// One sentence can still be over the limit; then fall back to single words.
			const bool too_long = static_cast<int>(encode(sentence).size()) > kMaxSourcePieces;
			const QStringList parts = too_long
				? sentence.split(QLatin1Char(' '), Qt::SkipEmptyParts)
				: QStringList{ sentence };
			for (const QString &part : parts)
			{
				const QString candidate = current.isEmpty()
					? part
					: current + QLatin1Char(' ') + part;
				if (!current.isEmpty() && static_cast<int>(encode(candidate).size()) > kMaxSourcePieces)
				{
					chunks.append(current);
					current = part;
				}
				else
					current = candidate;
			}
		}
		if (!current.isEmpty())
			chunks.append(current);
		return chunks;
	}

	bool translateLine(const QString &text, QString *translated, QString *error)
	{
		QStringList parts;
		for (const QString &chunk : splitForModel(text))
		{
			QString result;
			if (!translateOne(chunk, &result, error))
				return false;
			if (!result.isEmpty())
				parts.append(result);
		}
		*translated = parts.join(QLatin1Char(' ')).trimmed();
		return true;
	}

	bool translateOne(const QString &text, QString *translated, QString *error)
	{
		const std::vector<int64_t> ids = encode(text);
		if (ids.size() < 2)
		{
			*translated = text;
			return true;
		}

		auto memory = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
		const int64_t seq_len = static_cast<int64_t>(ids.size());
		std::vector<int64_t> input_ids = ids;
		std::vector<int64_t> attention(static_cast<size_t>(seq_len), 1);
		const std::array<int64_t, 2> seq_shape{ 1, seq_len };

		Ort::Value input_value = Ort::Value::CreateTensor(memory, input_ids.data(), input_ids.size(), seq_shape.data(), 2);
		Ort::Value attention_value = Ort::Value::CreateTensor(memory, attention.data(), attention.size(), seq_shape.data(), 2);
		const std::array<const char *, 2> encoder_names{ "input_ids", "attention_mask" };
		const std::array<const char *, 1> encoder_out{ "last_hidden_state" };

		std::array<Ort::Value, 2> enc_inputs;
		enc_inputs[0] = std::move(input_value);
		enc_inputs[1] = std::move(attention_value);
		std::vector<Ort::Value> encoder_outputs;
		try
		{
			encoder_outputs = encoder_->Run(Ort::RunOptions{ nullptr }, encoder_names.data(),
				enc_inputs.data(), 2, encoder_out.data(), 1);
		}
		catch (const Ort::Exception &exception)
		{
			*error = QStringLiteral("The offline model failed: %1").arg(exception.what());
			return false;
		}
		// The decoder takes three inputs: the mask, the encoder states and the prefix.
		std::array<Ort::Value, 3> dec_inputs;
		dec_inputs[0] = std::move(enc_inputs[1]);
		dec_inputs[1] = std::move(encoder_outputs.at(0));

		// Greedy decoding without a KV cache: the whole decoder prefix is fed back each
		// step. Slower than a cached decode, but every graph input stays the same shape
		// story the exported decoder_model_quantized.onnx was verified with.
		std::vector<int64_t> decoder{ pad_id_ };
		std::vector<int> generated;
		const std::array<const char *, 3> decoder_names{ "encoder_attention_mask", "encoder_hidden_states", "input_ids" };
		const std::array<const char *, 1> decoder_out{ "logits" };
		for (int step = 0; step < 64; ++step)
		{
			const std::array<int64_t, 2> dec_shape{ 1, static_cast<int64_t>(decoder.size()) };
			Ort::Value decoder_value = Ort::Value::CreateTensor(memory, decoder.data(), decoder.size(), dec_shape.data(), 2);
			dec_inputs[2] = std::move(decoder_value);
			std::vector<Ort::Value> outputs;
			try
			{
				outputs = decoder_->Run(Ort::RunOptions{ nullptr }, decoder_names.data(),
					dec_inputs.data(), 3, decoder_out.data(), 1);
			}
			catch (const Ort::Exception &exception)
			{
				*error = QStringLiteral("The offline model failed: %1").arg(exception.what());
				return false;
			}
			const auto shape = outputs.at(0).GetTensorTypeAndShapeInfo().GetShape();
			if (shape.size() < 3 || shape.at(2) <= 0)
			{
				*error = QStringLiteral("The offline model returned an unexpected shape");
				return false;
			}
			const int64_t vocab = shape.at(2);
			const float *logits = outputs.at(0).GetTensorData<float>();
			const float *last = logits + (static_cast<size_t>(decoder.size()) - 1) * static_cast<size_t>(vocab);
			int best = 0;
			for (int64_t i = 1; i < vocab; ++i)
			{
				if (last[i] > last[best])
					best = static_cast<int>(i);
			}
			if (best == eos_id_ || best == pad_id_)
				break;
			generated.push_back(best);
			decoder.push_back(best);
		}

		*translated = decode(generated);
		return true;
	}

	QString model_dir_;
	mutable QString pair_;
	mutable int pad_id_ = 0;
	mutable int eos_id_ = 0;
	mutable QHash<QString, int> vocab_to_id_;
	mutable QVector<QString> id_to_vocab_;
	mutable QMutex mutex_;
	mutable std::atomic<bool> ready_{ false };
	mutable std::unique_ptr<Ort::Env> env_{ std::make_unique<Ort::Env>(ORT_LOGGING_LEVEL_WARNING, "robzplay-translate") };
	mutable std::unique_ptr<sentencepiece::SentencePieceProcessor> source_spm_{
		std::make_unique<sentencepiece::SentencePieceProcessor>()
	};
	mutable std::unique_ptr<sentencepiece::SentencePieceProcessor> target_spm_{
		std::make_unique<sentencepiece::SentencePieceProcessor>()
	};
	mutable std::unique_ptr<Ort::Session> encoder_;
	mutable std::unique_ptr<Ort::Session> decoder_;
};

} // namespace

TranslationBackend *createLocalTranslationBackend(const QString &local_model_dir, QObject *parent)
{
	LocalMarianBackend *backend = new LocalMarianBackend(local_model_dir);
	backend->setParent(parent);
	return backend;
}

#endif // ROBZPLAY_HAVE_LOCAL_TRANSLATE
