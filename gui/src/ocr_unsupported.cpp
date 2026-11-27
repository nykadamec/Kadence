// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
// Robz Play - the OCR stand-in for platforms that have no backend yet.
//
// macOS reads the stream with Apple Vision (ocr_vision.mm). Windows will get the system
// OCR (Windows.Media.Ocr), Linux a bundled model; until then switching the translation on
// there says so instead of doing nothing quietly.

#include "ocrbackend.h"

namespace {

class UnsupportedOcrBackend : public OcrBackend
{
public:
	QString name() const override { return QStringLiteral("no OCR"); }

	bool available(QString *error) const override
	{
		if (error)
			*error = QStringLiteral("Reading the screen is only implemented for macOS so far");
		return false;
	}

	QVector<OcrBox> recognize(const QImage &image, const QStringList &languages, QString *error) override
	{
		Q_UNUSED(image);
		Q_UNUSED(languages);
		if (error)
			*error = QStringLiteral("Reading the screen is only implemented for macOS so far");
		return {};
	}
};

} // namespace

OcrBackend *createOcrBackend()
{
	return new UnsupportedOcrBackend;
}
