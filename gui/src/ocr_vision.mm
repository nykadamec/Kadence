// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL
// Robz Play - reading the text of a stream frame with Apple Vision.
//
// Vision ships with macOS, runs on the Neural Engine and needs no model to download, which
// is what makes it a good fit for a frame read a few times a second while the game runs.

#include "ocrbackend.h"

#include <QHash>
#include <QtGlobal>

#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <Vision/Vision.h>

namespace {

// Vision wants BCP-47 codes ("en-US"), the rest of the app talks in short ones.
QString visionLanguage(const QString &hint)
{
	static const QHash<QString, QString> known = {
		{ QStringLiteral("en"), QStringLiteral("en-US") },
		{ QStringLiteral("ja"), QStringLiteral("ja-JP") },
		{ QStringLiteral("ko"), QStringLiteral("ko-KR") },
		{ QStringLiteral("zh"), QStringLiteral("zh-Hans") },
		{ QStringLiteral("cs"), QStringLiteral("cs-CZ") },
		{ QStringLiteral("sk"), QStringLiteral("sk-SK") },
		{ QStringLiteral("pl"), QStringLiteral("pl-PL") },
		{ QStringLiteral("de"), QStringLiteral("de-DE") },
		{ QStringLiteral("fr"), QStringLiteral("fr-FR") },
		{ QStringLiteral("es"), QStringLiteral("es-ES") },
		{ QStringLiteral("it"), QStringLiteral("it-IT") },
		{ QStringLiteral("pt"), QStringLiteral("pt-BR") },
		{ QStringLiteral("ru"), QStringLiteral("ru-RU") },
		{ QStringLiteral("uk"), QStringLiteral("uk-UA") },
		{ QStringLiteral("tr"), QStringLiteral("tr-TR") },
		{ QStringLiteral("nl"), QStringLiteral("nl-NL") },
		{ QStringLiteral("sv"), QStringLiteral("sv-SE") },
		{ QStringLiteral("da"), QStringLiteral("da-DK") },
		{ QStringLiteral("fi"), QStringLiteral("fi-FI") },
		{ QStringLiteral("nb"), QStringLiteral("nb-NO") },
		{ QStringLiteral("hu"), QStringLiteral("hu-HU") },
		{ QStringLiteral("ro"), QStringLiteral("ro-RO") },
		{ QStringLiteral("el"), QStringLiteral("el-GR") },
		{ QStringLiteral("he"), QStringLiteral("he-IL") },
		{ QStringLiteral("ar"), QStringLiteral("ar-SA") },
		{ QStringLiteral("hi"), QStringLiteral("hi-IN") },
		{ QStringLiteral("th"), QStringLiteral("th-TH") },
		{ QStringLiteral("vi"), QStringLiteral("vi-VT") },
		{ QStringLiteral("id"), QStringLiteral("id-ID") },
	};
	if (hint.contains(QLatin1Char('-')))
		return hint;
	return known.value(hint.toLower());
}

class VisionOcrBackend : public OcrBackend
{
public:
	QString name() const override { return QStringLiteral("Apple Vision"); }

	bool available(QString *error) const override
	{
		if (@available(macOS 10.15, *))
			return true;
		if (error)
			*error = QStringLiteral("Apple Vision needs macOS 10.15 or newer");
		return false;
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

		@autoreleasepool
		{
			const QImage rgb = image.format() == QImage::Format_RGB32 ? image : image.convertToFormat(QImage::Format_RGB32);

			CGColorSpaceRef color_space = CGColorSpaceCreateDeviceRGB();
			CGDataProviderRef provider = CGDataProviderCreateWithData(nullptr, const_cast<uchar *>(rgb.constBits()),
				static_cast<size_t>(rgb.sizeInBytes()), nullptr);
			CGImageRef cg_image = CGImageCreate(static_cast<size_t>(rgb.width()), static_cast<size_t>(rgb.height()), 8, 32,
				static_cast<size_t>(rgb.bytesPerLine()), color_space,
				static_cast<CGBitmapInfo>(kCGImageAlphaNoneSkipFirst | kCGBitmapByteOrder32Little),
				provider, nullptr, false, kCGRenderingIntentDefault);
			if (!cg_image)
			{
				if (error)
					*error = QStringLiteral("the picture could not be handed to Vision");
				if (provider)
					CGDataProviderRelease(provider);
				CGColorSpaceRelease(color_space);
				return boxes;
			}

			VNImageRequestHandler *handler = [[VNImageRequestHandler alloc] initWithCGImage:cg_image options:@{}];
			VNRecognizeTextRequest *request = [[VNRecognizeTextRequest alloc] init];
			// Accurate is the only level worth having on game fonts; it still costs only a
			// few tens of milliseconds on a 1080p frame on Apple Silicon.
			request.recognitionLevel = VNRequestTextRecognitionLevelAccurate;
			// HUD words and names are not sentences; correction turns them into other words.
			request.usesLanguageCorrection = NO;
			if (@available(macOS 13.0, *))
				request.automaticallyDetectsLanguage = YES;

			NSMutableArray<NSString *> *vision_languages = [NSMutableArray array];
			for (const QString &language : languages)
			{
				const QString code = visionLanguage(language);
				if (!code.isEmpty())
					[vision_languages addObject:code.toNSString()];
			}
			if (vision_languages.count > 0)
				request.recognitionLanguages = vision_languages;
			else if (@available(macOS 13.0, *))
			{
				// detection does the work; the list still has to hold something valid
			}
			else
				request.recognitionLanguages = @[ @"en-US" ];

			NSError *vision_error = nil;
			if (![handler performRequests:@[ request ] error:&vision_error])
			{
				if (error)
					*error = vision_error.localizedDescription
						? QString::fromNSString(vision_error.localizedDescription)
						: QStringLiteral("Vision could not read the picture");
			}
			else
			{
				for (VNRecognizedTextObservation *observation in request.results)
				{
					VNRecognizedText *best = [[observation topCandidates:1] firstObject];
					if (!best || best.string.length == 0)
						continue;

					const CGRect bounding = observation.boundingBox;
					OcrBox box;
					box.text = QString::fromNSString(best.string).trimmed();
					// Vision counts from the bottom left; the overlay counts from the top.
					box.rect = QRectF(bounding.origin.x,
						1.0 - bounding.origin.y - bounding.size.height,
						bounding.size.width, bounding.size.height);
					box.confidence = best.confidence;
					if (!box.text.isEmpty() && box.rect.width() > 0.0 && box.rect.height() > 0.0)
						boxes.append(box);
				}
			}

			CGImageRelease(cg_image);
			CGDataProviderRelease(provider);
			CGColorSpaceRelease(color_space);
		}

		return boxes;
	}
};

} // namespace

OcrBackend *createOcrBackend()
{
	return new VisionOcrBackend;
}
