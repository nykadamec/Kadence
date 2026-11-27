// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
// Robz Play - reading the text of the stream and translating it.
//
// The frames are already in the process, so unlike a screen translator nothing has to be
// captured from the desktop: the decoder hands every frame to submitFrame(), a worker
// thread reads the text with the platform OCR and the translated lines are handed to
// TranslationOverlay.qml, which draws them where the original text was.
//
// Everything is optional and off by default. The regular settings (on/off, languages and
// how often a frame is read) live in the settings interface; the variables below are only
// for trying the pipeline without a console.
//
//   ROBZPLAY_TRANSLATE_TEST_IMAGE   read this picture instead of the stream and log it
//   ROBZPLAY_TRANSLATE_TEST_EXIT    quit once that picture has been translated

#ifndef ROBZPLAY_GAMETRANSLATION_H
#define ROBZPLAY_GAMETRANSLATION_H

#include "ocrbackend.h"

#include <QHash>
#include <QImage>
#include <QMutex>
#include <QObject>
#include <QQueue>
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

	// Takes ownership of the frame and replaces one that has not been read yet.
	void submit(AVFrame *frame);
	// Reads a picture from disk instead of a frame. Loading and reading happen on the worker,
	// so trying the pipeline never blocks the interface.
	void submitImageFile(const QString &path);
	void stop();
	// False when nothing new has been read since the last call.
	bool takeResult(TranslationResult &result);

signals:
	void resultReady();

protected:
	void run() override;

private:
	QStringList languages_;
	QMutex mutex_;
	QWaitCondition wake_;
	AVFrame *pending_ = nullptr;
	QString pending_image_path_;
	TranslationResult result_;
	bool has_result_ = false;
	std::atomic<bool> stopping_{ false };
};

class GameTranslation : public QObject
{
	Q_OBJECT

	Q_PROPERTY(bool enabled READ enabled WRITE setEnabled NOTIFY enabledChanged)
	Q_PROPERTY(bool available READ available CONSTANT)
	Q_PROPERTY(QString status READ status NOTIFY statusChanged)
	Q_PROPERTY(QVariantList boxes READ boxes NOTIFY boxesChanged)
	Q_PROPERTY(int frameWidth READ frameWidth NOTIFY frameSizeChanged)
	Q_PROPERTY(int frameHeight READ frameHeight NOTIFY frameSizeChanged)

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

	// Applies the values from the settings. Safe to call at any time; changing a language
	// drops the old translations and restarts the reader.
	void configure(const QString &target, const QString &source, int interval_ms);

	// Called from the frame thread for every decoded frame. Cheap when off or throttled.
	void submitFrame(const AVFrame *frame);

	// Runs the whole pipeline on a picture, so it can be tried without a console.
	Q_INVOKABLE void translateImage(const QString &path);

signals:
	void enabledChanged();
	void statusChanged();
	void boxesChanged();
	void frameSizeChanged();

private:
	void startWorker();
	void handleResult();
	void publishBoxes();
	void requestNext();
	void finishReply();
	void finishTestIfDone();
	void setStatus(const QString &status);

	QString target_;
	QString source_;
	qint64 interval_us_ = 350000;

	QString status_;
	QVariantList boxes_;
	QVector<OcrBox> last_boxes_;
	int frame_width_ = 0;
	int frame_height_ = 0;
	int empty_passes_ = 0;

	QHash<QString, QString> cache_;
	QQueue<QString> pending_texts_;
	QSet<QString> queued_texts_;

	QNetworkAccessManager *network_ = nullptr;
	QNetworkReply *reply_ = nullptr;
	QString reply_text_;
	int backoff_ms_ = 1500;

	TranslationWorker *worker_ = nullptr;
	std::atomic<int> enabled_{ 0 };
	std::atomic<qint64> last_submit_us_{ 0 };

	bool test_exit_ = false;
	bool test_image_done_ = false;
};

#endif // ROBZPLAY_GAMETRANSLATION_H
