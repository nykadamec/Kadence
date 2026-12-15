// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
// Robz Play - reading the text of the stream and translating it.
//
// The frames are already in the process, so unlike a screen translator nothing has to be
// captured from the desktop: the decoder hands every frame to submitFrame(), a worker
// thread reads the text with the platform OCR (only inside the chosen screen region) and
// a TranslationBackend translates the lines; the results are handed to
// TranslationOverlay.qml, which draws them where the original text was.
//
// Everything is optional and off by default. The regular settings (on/off, languages,
// engine, region and how often a frame is read) live in the settings interface; the
// variables below are only for trying the pipeline without a console.
//
//   ROBZPLAY_TRANSLATE_TEST_IMAGE   read this picture instead of the stream and log it
//   ROBZPLAY_TRANSLATE_TEST_EXIT    quit once that picture has been translated
//   ROBZPLAY_TRANSLATE_REGION       "x,y,w,h" normalised rectangle (0..1), overrides settings
//   ROBZPLAY_TRANSLATE_ENGINE       google | local | llm, overrides settings
//   ROBZPLAY_TRANSLATE_OCR          system | vision, overrides settings
//   ROBZPLAY_TRANSLATE_OCR_ENDPOINT OpenAI-compatible URL for the vision reader
//   ROBZPLAY_TRANSLATE_OCR_MODEL    model name for the vision reader
//   ROBZPLAY_TRANSLATE_OCR_KEY      Bearer token for the vision reader
//   ROBZPLAY_TRANSLATE_OCR_INTERVAL_MS  how often the vision reader may be asked

#ifndef ROBZPLAY_GAMETRANSLATION_H
#define ROBZPLAY_GAMETRANSLATION_H

#include "ocrbackend.h"
#include "translationbackend.h"

#include <QHash>
#include <QImage>
#include <QMutex>
#include <QObject>
#include <QQueue>
#include <QRectF>
#include <QSet>
#include <QString>
#include <QStringList>
#include <QVariantList>
#include <QVector>
#include <QWaitCondition>

#include <QThread>

#include <atomic>

struct AVFrame;
class QNetworkAccessManager;
class QNetworkReply;

// What one pass over a frame found.
struct TranslationResult
{
	QVector<OcrBox> boxes;
	int frame_width = 0;
	int frame_height = 0;
	QString error;
	// true when the pass read a picture handed in by translateImage() rather than a frame
	bool test_image = false;
	// The region this pass was asked to read, in full-frame normalised coordinates.
	QRectF region = QRectF(0.0, 0.0, 1.0, 1.0);
};

// Reads frames off the main thread: converting a 1080p picture and running OCR on it takes
// long enough that doing it while drawing the stream would show.
class TranslationWorker : public QThread
{
	Q_OBJECT

public:
	explicit TranslationWorker(QStringList languages, QObject *parent = nullptr);
	~TranslationWorker() override;

	// Changes the languages Vision is asked to read. Called while the worker is stopped.
	void setLanguages(const QStringList &languages);
	// Which reader to use ("system" or "vision") and how the vision model is reached.
	// Called while the worker is stopped: run() builds the reader when the thread starts.
	void setOcrConfig(const QString &engine, const OcrVisionConfig &config);

	// Takes ownership of the frame and replaces one that has not been read yet. The region
	// is snapshotted with the job, so a settings change cannot shift the coordinates of a
	// frame that is already on its way.
	void submit(AVFrame *frame, const QRectF &region);
	// Reads a picture from disk instead of a frame. Loading and reading happen on the worker,
	// so trying the pipeline never blocks the interface.
	void submitImageFile(const QString &path, const QRectF &region);
	void stop();
	void resume();
	// False when nothing new has been read since the last call.
	bool takeResult(TranslationResult &result);

signals:
	void resultReady();

protected:
	void run() override;

private:
	QStringList languages_;
	QString ocr_engine_ = QStringLiteral("system");
	OcrVisionConfig ocr_config_;
	QMutex mutex_;
	QWaitCondition wake_;
	AVFrame *pending_ = nullptr;
	QString pending_image_path_;
	QRectF pending_region_ = QRectF(0.0, 0.0, 1.0, 1.0);
	TranslationResult result_;
	bool has_result_ = false;
	std::atomic<bool> stopping_{ false };
};

class GameTranslation : public QObject
{
	Q_OBJECT

	Q_PROPERTY(bool enabled READ enabled WRITE setEnabled NOTIFY enabledChanged)
	Q_PROPERTY(bool available READ available NOTIFY availableChanged)
	Q_PROPERTY(QString status READ status NOTIFY statusChanged)
	Q_PROPERTY(QVariantList boxes READ boxes NOTIFY boxesChanged)
	Q_PROPERTY(int frameWidth READ frameWidth NOTIFY frameSizeChanged)
	Q_PROPERTY(int frameHeight READ frameHeight NOTIFY frameSizeChanged)
	Q_PROPERTY(bool regionEditing READ regionEditing WRITE setRegionEditing NOTIFY regionEditingChanged)
	Q_PROPERTY(double regionX READ regionX NOTIFY regionChanged)
	Q_PROPERTY(double regionY READ regionY NOTIFY regionChanged)
	Q_PROPERTY(double regionW READ regionW NOTIFY regionChanged)
	Q_PROPERTY(double regionH READ regionH NOTIFY regionChanged)
	Q_PROPERTY(QStringList installedModels READ installedModels NOTIFY installedModelsChanged)
	Q_PROPERTY(int modelDownloadProgress READ modelDownloadProgress NOTIFY modelDownloadChanged)
	Q_PROPERTY(bool downloadingModel READ downloadingModel NOTIFY modelDownloadChanged)

public:
	explicit GameTranslation(QObject *parent = nullptr);
	~GameTranslation() override;

	bool enabled() const { return enabled_.load(std::memory_order_relaxed) != 0; }
	void setEnabled(bool enabled);
	bool available() const;

	QString status() const { return status_; }
	QVariantList boxes() const { return boxes_; }
	int frameWidth() const { return frame_width_; }
	int frameHeight() const { return frame_height_; }

	bool regionEditing() const { return region_editing_; }
	void setRegionEditing(bool editing);
	double regionX() const { return region_.x(); }
	double regionY() const { return region_.y(); }
	double regionW() const { return region_.width(); }
	double regionH() const { return region_.height(); }

	QStringList installedModels() const { return availableTranslationModels(); }
	int modelDownloadProgress() const { return model_download_progress_; }
	bool downloadingModel() const { return download_reply_ != nullptr; }

	// Applies the values from the settings. Safe to call at any time; changing a language
	// or the engine drops the old translations and restarts the reader.
	void configure(const QString &target, const QString &source, int interval_ms,
		const QString &engine, bool fallback, const QString &llm_endpoint,
		const QString &llm_model, const QString &llm_api_key, const QString &glossary,
		const QRectF &region, const QString &model_base_url);

	// Which engine reads the picture ("system" or "vision") and where that vision model
	// lives. Restarts the reader when it changes, so a new endpoint is used at once.
	void setOcrConfig(const QString &engine, const OcrVisionConfig &config);

	// Called from the frame thread for every decoded frame. Cheap when off or throttled.
	void submitFrame(const AVFrame *frame);

	// Runs the whole pipeline on a picture, so it can be tried without a console.
	Q_INVOKABLE void translateImage(const QString &path);

	// Downloads one offline model pair ("en-cs") file by file into the models folder and
	// verifies that model.onnx arrived; the settings dialog shows modelDownloadProgress.
	Q_INVOKABLE void downloadModel(const QString &pair);
	Q_INVOKABLE void cancelModelDownload();

signals:
	void enabledChanged();
	void statusChanged();
	void availableChanged();
	void boxesChanged();
	void frameSizeChanged();
	void regionEditingChanged();
	void regionChanged();
	void installedModelsChanged();
	void modelDownloadChanged();

private:
	void startWorker();
	void handleResult();
	void publishBoxes();
	void requestTranslations();
	void finishTranslations(const TranslationOutcome &outcome, const QStringList &texts, const QStringList &keys);
	void finishTestIfDone();
	void setStatus(const QString &status);
	void rebuildBackend();
	QString cacheKey(const QString &text) const;
	QString localModelDirForPair() const;

	void startNextModelFile();
	void finishModelDownload(const QString &error);

	QString target_;
	QString source_;
	qint64 interval_us_ = 350000;
	QString engine_ = QStringLiteral("google");
	bool fallback_ = true;
	QString llm_endpoint_;
	QString llm_model_;
	QString llm_api_key_;
	QString ocr_engine_ = QStringLiteral("system");
	OcrVisionConfig ocr_config_;
	QString glossary_;
	QString model_base_url_;
	QRectF region_ = QRectF(0.0, 0.0, 1.0, 1.0);

	QString status_;
	QVariantList boxes_;
	QVector<OcrBox> last_boxes_;
	int frame_width_ = 0;
	int frame_height_ = 0;
	int empty_passes_ = 0;
	bool region_editing_ = false;

	// Cache and queue are keyed by cacheKey(text), which carries engine and languages so
	// switching either never serves a translation made for the other pair.
	QHash<QString, QString> cache_;
	QQueue<QString> pending_texts_;
	QSet<QString> queued_texts_;

	TranslationBackend *backend_ = nullptr;
	bool translation_in_flight_ = false;
	QStringList in_flight_texts_;
	int backoff_ms_ = 1500;
	// Identifies the current request, so a watchdog can tell a stale one from a live one.
	quint64 in_flight_token_ = 0;
	// Lines the engine could not translate, so one impossible phrase cannot be retried forever.
	QHash<QString, int> line_failures_;

	QNetworkAccessManager *network_ = nullptr;

	// Offline model download state (one pair, files fetched in order).
	QNetworkReply *download_reply_ = nullptr;
	QString download_pair_;
	QString download_current_file_;
	int model_download_progress_ = -1;
	QStringList download_files_;
	QStringList download_urls_;
	int download_total_ = 0;

	TranslationWorker *worker_ = nullptr;
	std::atomic<int> enabled_{ 0 };
	std::atomic<qint64> last_submit_us_{ 0 };

	bool test_exit_ = false;
	bool test_image_done_ = false;
};

#endif // ROBZPLAY_GAMETRANSLATION_H
