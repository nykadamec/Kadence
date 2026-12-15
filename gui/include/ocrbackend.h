// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
// Robz Play - reading the text of one picture.
//
// The stream is already in the process, so there is nothing to capture: the decoder hands
// a frame to GameTranslation, it is turned into a QImage and an OcrBackend reads the text
// off it. Each platform has its own engine (Apple Vision on macOS), chosen by
// createOcrBackend() when the translation is switched on.

#ifndef ROBZPLAY_OCRBACKEND_H
#define ROBZPLAY_OCRBACKEND_H

#include <QColor>
#include <QImage>
#include <QRectF>
#include <QString>
#include <QStringList>
#include <QVector>

// One line of text found on the screen, in coordinates of the frame it came from.
struct OcrBox
{
	QString text;
	// Normalised to the frame, origin top left, so the overlay can place it whatever the
	// stream resolution or the size of the window is.
	QRectF rect;
	float confidence = 0.0f;
	// The colour of the picture under the text, so the overlay can hide the original.
	QColor background;
};

// Reads the text of one picture. Implemented per platform, see createOcrBackend().
class OcrBackend
{
public:
	virtual ~OcrBackend() = default;

	// What the user is shown in the status line, e.g. "Apple Vision".
	virtual QString name() const = 0;
	// False when the platform has no OCR at all; the reason then goes into *error.
	virtual bool available(QString *error) const = 0;
	// languages are hints such as "en" or "ja"; an empty list means "work it out".
	virtual QVector<OcrBox> recognize(const QImage &image, const QStringList &languages, QString *error) = 0;
};

// The backend of the platform this was built for. Never null; ask available() whether it
// can do anything.
OcrBackend *createOcrBackend();

// Reading the picture with a vision model instead of the platform engine. It is slower and
// needs the network, but it reads stylised game fonts the system engine gives up on, and
// it is the only reader on Windows and Linux.
struct OcrVisionConfig
{
	// OpenAI-compatible chat completions URL, e.g.
	// https://openrouter.ai/api/v1/chat/completions
	QString endpoint;
	// Model name as the endpoint knows it, e.g. nvidia/nemotron-3.5-super-vl:free
	QString model;
	// Sent as a Bearer token; empty means no Authorization header.
	QString api_key;
	// Free tiers count requests per minute, so reads are spaced out; until the next one is
	// due the previous lines are handed back again instead of the screen going blank.
	int min_interval_ms = 3000;
};

// "system" reads with the engine above, "vision" sends the picture to the model in config.
// Never null; ask available() whether it can do anything.
OcrBackend *createOcrBackend(const QString &engine, const OcrVisionConfig &config);

#endif // ROBZPLAY_OCRBACKEND_H
