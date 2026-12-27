// SPDX-License-Identifier: LicenseRef-AGPL-3.0-only-OpenSSL

#ifndef CHIAKI_SETTINGS_H
#define CHIAKI_SETTINGS_H

#include <chiaki/session.h>

#include "host.h"

#include <QSettings>
#include <QList>
#include <QMap>
#include <QRect>
#include <QRectF>

enum class ControllerButtonExt
{
	// must not overlap with ChiakiControllerButton and ChiakiControllerAnalogButton
	ANALOG_STICK_LEFT_X_UP = (1 << 18),
	ANALOG_STICK_LEFT_X_DOWN = (1 << 19),
	ANALOG_STICK_LEFT_Y_UP = (1 << 20),
	ANALOG_STICK_LEFT_Y_DOWN = (1 << 21),
	ANALOG_STICK_RIGHT_X_UP = (1 << 22),
	ANALOG_STICK_RIGHT_X_DOWN = (1 << 23),
	ANALOG_STICK_RIGHT_Y_UP = (1 << 24),
	ANALOG_STICK_RIGHT_Y_DOWN = (1 << 25),
	ANALOG_STICK_LEFT_X = (1 << 26),
	ANALOG_STICK_LEFT_Y = (1 << 27),
	ANALOG_STICK_RIGHT_X = (1 << 28),
	ANALOG_STICK_RIGHT_Y = (1 << 29),
	MISC1 = (1 << 30),
};

enum class RumbleHapticsIntensity
{
	Off,
	VeryWeak,
	Weak,
	Normal,
	Strong,
	VeryStrong
};

enum class DisconnectAction
{
	AlwaysNothing,
	AlwaysSleep,
	Ask
};

enum class SuspendAction
{
	Nothing,
	Sleep,
};

enum class Decoder
{
	Ffmpeg,
	Pi
};

enum class PlaceboPreset {
	Fast,
	Default,
	HighQuality,
	HighQualitySpatial,
	HighQualityAdvancedSpatial,
	Custom
};

enum class RenderBackend {
	Vulkan,
	OpenGL
};

enum class WindowType {
	SelectedResolution,
	CustomResolution,
	AdjustableResolution,
	Fullscreen,
	Zoom,
	Stretch
};

enum class PlaceboUpscaler {
	None,
	Nearest,
	Bilinear,
	Oversample,
	Bicubic,
	Gaussian,
	CatmullRom,
	Lanczos,
	EwaLanczos,
	EwaLanczosSharp,
	EwaLanczos4Sharpest,
	FSR,
	FSRCNNX8,
	FSRCNNX16,
	// Appended last so the QML combo indices of the existing entries stay valid.
	Spline36
};

enum class PlaceboDownscaler {
	None,
	Box,
	Hermite,
	Bilinear,
	Bicubic,
	Gaussian,
	CatmullRom,
	Mitchell,
	Lanczos
};

enum class PlaceboFrameMixer {
	None,
	Oversample,
	Hermite,
	Linear,
	Cubic
};

enum class PlaceboDeinterlacePreset {
	Default,
};

enum class PlaceboDeinterlaceAlgorithm {
	Weave,
	Bob,
	Yadif,
	Bwdif,
};

enum class PlaceboDebandPreset {
	None,
	Default
};

enum class PlaceboSigmoidPreset {
	None,
	Default
};

enum class PlaceboColorAdjustmentPreset {
	None,
	Neutral
};

enum class PlaceboPeakDetectionPreset {
	None,
	Default,
	HighQuality
};

enum class PlaceboColorMappingPreset {
	None,
	Default,
	HighQuality
};

enum class PlaceboGamutMappingFunction {
	Clip,
	Perceptual,
	SoftClip,
	Relative,
	Saturation,
	Absolute,
	Desaturate,
	Darken,
	Highlight,
	Linear
};

enum class PlaceboToneMappingFunction {
	Clip,
	Spline,
	St209440,
	St209410,
	Bt2390,
	Bt2446a,
	Reinhard,
	Mobius,
	Hable,
	Gamma,
	Linear,
	LinearLight
};

enum class PlaceboToneMappingMetadata {
	Any,
	None,
	Hdr10,
	Hdr10Plus,
	CieY
};

class Settings : public QObject
{
	Q_OBJECT

	private:
		QSettings settings;
		QSettings default_settings;
		QSettings placebo_settings;
		QString time_format;
		QMap<HostMAC, HiddenHost> hidden_hosts;

		QMap<HostMAC, RegisteredHost> registered_hosts;
		QMap<QString, RegisteredHost> nickname_registered_hosts;
		QMap<QString, QString> controller_mappings;
		QList<QString> profiles;
		size_t ps4s_registered;
		QMap<int, ManualHost> manual_hosts;
		int manual_hosts_id_next;

		void LoadRegisteredHosts(QSettings *qsettings = nullptr);
		void SaveRegisteredHosts(QSettings *qsettings = nullptr);

		void LoadHiddenHosts(QSettings *qsettings = nullptr);
		void SaveHiddenHosts(QSettings *qsettings = nullptr);

		void LoadManualHosts(QSettings *qsettings = nullptr);
		void SaveManualHosts(QSettings *qsettings = nullptr);

		void LoadControllerMappings(QSettings *qsettings = nullptr);
		void SaveControllerMappings(QSettings *qsettings = nullptr);

		void LoadProfiles();
		void SaveProfiles();

	public:
		explicit Settings(const QString &conf, QObject *parent = nullptr);

		void ExportSettings(QString filepath);
		void ImportSettings(QString filepath);

		void ExportPlaceboSettings(QString filepath);
		void ImportPlaceboSettings(QString filepath);

		QMap<QString, QString> GetPlaceboValues();

		ChiakiDisableAudioVideo GetAudioVideoDisabled() const       { return static_cast<ChiakiDisableAudioVideo>(settings.value("settings/audio_video_disabled", 0).toInt()); }
		void SetAudioVideoDisabled(ChiakiDisableAudioVideo disabled) { settings.setValue("settings/audio_video_disabled", disabled); }

		bool GetDiscoveryEnabled() const		{ return settings.value("settings/auto_discovery", true).toBool(); }
		void SetDiscoveryEnabled(bool enabled)	{ settings.setValue("settings/auto_discovery", enabled); }

		QRect GetGeometry() const;
		void SetGeometry(QRect geometry);

		QRect GetStreamGeometry() const;
		void SetStreamGeometry(QRect geometry);

		bool GetRemotePlayAsk() const           { return settings.value("settings/remote_play_ask", true).toBool(); }
		void SetRemotePlayAsk(bool asked)       { settings.setValue("settings/remote_play_ask", asked); }

		bool GetAddSteamShortcutAsk() const           { return settings.value("settings/add_steam_shortcut_ask", true).toBool(); }
		void SetAddSteamShortcutAsk(bool asked)       { settings.setValue("settings/add_steam_shortcut_ask", asked); }

		bool GetLogVerbose() const 				{ return settings.value("settings/log_verbose", false).toBool(); }
		void SetLogVerbose(bool enabled)		{ settings.setValue("settings/log_verbose", enabled); }
		bool GetLogSanitize() const            { return settings.value("settings/log_sanitize", true).toBool(); }
		void SetLogSanitize(bool enabled)      { settings.setValue("settings/log_sanitize", enabled); }
		// V-Sync is on unless the user has explicitly switched it off. It avoids tearing,
		// which is especially visible in steady motion with frame generation.
		bool GetVSyncEnabled() const           { return settings.value("settings/vsync", true).toBool(); }
		void SetVSyncEnabled(bool enabled)     { settings.setValue("settings/vsync", enabled); }
		uint32_t GetLogLevelMask();

		bool GetHideCursor() const				{ return settings.value("settings/hide_cursor", true).toBool(); }
		void SetHideCursor(bool enabled)		{ settings.setValue("settings/hide_cursor", enabled); }

		RumbleHapticsIntensity GetRumbleHapticsIntensity() const;
		void SetRumbleHapticsIntensity(RumbleHapticsIntensity intensity);

		// Robz Play frame generation
		bool GetFrameGenEnabled() const            { return settings.value("settings/framegen_enabled", true).toBool(); }
		void SetFrameGenEnabled(bool enabled)      { settings.setValue("settings/framegen_enabled", enabled); }
		int GetFrameGenFlowDivisor() const
		{
			// 0 = Auto (Smart 60/120 FPS Lock), 1 = High (100%), 2 = Balanced (50%), 3 = Performance (33%), 4 = Fast (25%)
#if defined(Q_OS_MACOS)
			const int default_div = 0;
#else
			const int default_div = 1;
#endif
			const int divisor = settings.value("settings/framegen_flow_divisor", default_div).toInt();
			return (divisor >= 0 && divisor <= 4) ? divisor : default_div;
		}
		void SetFrameGenFlowDivisor(int divisor)   { settings.setValue("settings/framegen_flow_divisor", qBound(0, divisor, 4)); }
		bool GetFrameGenAutoScale() const          { return settings.value("settings/framegen_auto_scale", true).toBool(); }
		void SetFrameGenAutoScale(bool enabled)    { settings.setValue("settings/framegen_auto_scale", enabled); }
		// Target rate of frame generation. 0 follows the monitor's refresh rate (A4): 60 on a
		// 60 Hz screen, 120 on a ProMotion one, so the cadence matches the display instead of
		// a fixed choice.
		int GetFrameGenTargetFpsRaw() const
		{
			const int value = settings.value("settings/framegen_target_fps", 60).toInt();
			return value == 0 ? 0 : (value >= 100 ? 120 : 60);
		}
		int GetFrameGenTargetFps() const
		{
			const int value = GetFrameGenTargetFpsRaw();
			return value == 0 ? 60 : value;
		}
		void SetFrameGenTargetFps(int fps)         { settings.setValue("settings/framegen_target_fps", qBound(0, fps, 120)); }
		bool GetFrameGenProtectStatic() const      { return settings.value("settings/framegen_protect_static", true).toBool(); }
		void SetFrameGenProtectStatic(bool enabled) { settings.setValue("settings/framegen_protect_static", enabled); }
		// Damp the flicker of fine patterns in generated frames (A5): where the two real
		// frames agree, a generated pixel leans on the previous generated frame. Off by
		// default: it is an extra pass over every pixel, and the plain picture is what the
		// app showed before this existed.
		bool GetFrameGenDampFlicker() const         { return settings.value("settings/framegen_damp_flicker", false).toBool(); }
		void SetFrameGenDampFlicker(bool enabled)   { settings.setValue("settings/framegen_damp_flicker", enabled); }
		// Smooth dips below the game's frame rate (robzfg::OutputTimeline::setDipSmoothing):
		// a hole gets a generated picture in every slot, the picture delay grows by a slot.
		// Off by default: it changes the timing of everything after a dip, so it is opt-in.
		bool GetFrameGenDipSmoothing() const        { return settings.value("settings/framegen_dip_smoothing", false).toBool(); }
		void SetFrameGenDipSmoothing(bool enabled)  { settings.setValue("settings/framegen_dip_smoothing", enabled); }
		// The game is locked at 30 fps: every second stream slot is a repeat, whatever the
		// picture says (see FrameGenStage::Config::force_30fps).
		bool GetFrameGenForce30Fps() const          { return settings.value("settings/framegen_force_30fps", false).toBool(); }
		void SetFrameGenForce30Fps(bool enabled)    { settings.setValue("settings/framegen_force_30fps", enabled); }
		// Test mode: every other frame is left out, generated again and compared with the real
		// one, so the quality of frame generation can be checked on a 60 fps game.
		bool GetFrameGenTestMode() const            { return settings.value("settings/framegen_test_mode", false).toBool(); }
		void SetFrameGenTestMode(bool enabled)      { settings.setValue("settings/framegen_test_mode", enabled); }
		// Stream recovery: reconnect on its own when a running stream drops.
		bool GetAutoReconnect() const               { return settings.value("settings/auto_reconnect", true).toBool(); }
		void SetAutoReconnect(bool enabled)         { settings.setValue("settings/auto_reconnect", enabled); }
		// HDR streams are tone mapped to SDR for displays that are not HDR.
		bool GetHdrToSdr() const                    { return settings.value("settings/hdr_to_sdr", true).toBool(); }
		void SetHdrToSdr(bool enabled)              { settings.setValue("settings/hdr_to_sdr", enabled); }
		// Colour look: path to a .cube 3D LUT, empty for none (applied by libplacebo).
		QString GetLutPath() const                  { return settings.value("settings/lut_path", "").toString(); }
		void SetLutPath(const QString &path)        { settings.setValue("settings/lut_path", path); }
		// Warn when the console sends much less than the bitrate set in the stream settings.
		bool GetLowBitrateWarning() const           { return settings.value("settings/low_bitrate_warning", true).toBool(); }
		void SetLowBitrateWarning(bool enabled)     { settings.setValue("settings/low_bitrate_warning", enabled); }
		// Show the stream check (a short summary) when the stream ends.
		bool GetStreamReport() const                { return settings.value("settings/stream_report", true).toBool(); }
		void SetStreamReport(bool enabled)          { settings.setValue("settings/stream_report", enabled); }
		// Robz Play AI Super Resolution (upscale):
		//   0 = Off, 1 = Auto (next step above the stream resolution),
		//   2 = 1080p, 3 = 1440p, 4 = 4K. Off by default until the model is bundled.
		int GetSuperResolution() const             { return qBound(0, settings.value("settings/super_resolution", 0).toInt(), 4); }
		void SetSuperResolution(int mode)           { settings.setValue("settings/super_resolution", qBound(0, mode, 4)); }
		// Which super resolution model: "anime" is the bundled one (made for cartoons);
		// "real" uses a model from the app's data folder, for real footage (C1).
		QString GetSuperResModel() const            { return settings.value("settings/superres_model", "anime").toString() == "real" ? "real" : "anime"; }
		void SetSuperResModel(const QString &model) { settings.setValue("settings/superres_model", model == "real" ? "real" : "anime"); }
		// Robz Play screen translation: Czech by default, source detected. The on/off switch
		// is not stored: the translation only ever starts when the user asks for it.
		QString GetTranslateTarget() const         { return settings.value("settings/translate_target", "cs").toString(); }
		void SetTranslateTarget(const QString &language) { settings.setValue("settings/translate_target", language); }
		QString GetTranslateSource() const         { return settings.value("settings/translate_source", "").toString(); }
		void SetTranslateSource(const QString &language) { settings.setValue("settings/translate_source", language); }
		int GetTranslateInterval() const           { return qBound(100, settings.value("settings/translate_interval", 350).toInt(), 2000); }
		void SetTranslateInterval(int ms)          { settings.setValue("settings/translate_interval", qBound(100, ms, 2000)); }
		// Which part of the stream picture is read and translated, as a preset name plus a
		// normalised rectangle (0..1, origin top left). "full" reads everything as before.
		QString GetTranslateRegionPreset() const
		{
			const QString preset = settings.value("settings/translate_region_preset", "full").toString();
			return (preset == "bottom" || preset == "top" || preset == "center" || preset == "custom") ? preset : QStringLiteral("full");
		}
		void SetTranslateRegionPreset(const QString &preset)
		{
			settings.setValue("settings/translate_region_preset",
				(preset == "bottom" || preset == "top" || preset == "center" || preset == "custom") ? preset : QStringLiteral("full"));
		}
		// The effective rectangle for the preset; "custom" uses the stored coordinates a
		// region drawn over the stream saved. Always inside the frame and never degenerate.
		QRectF GetTranslateRegion() const
		{
			const QString preset = GetTranslateRegionPreset();
			if (preset == "bottom")
				return QRectF(0.0, 0.62, 1.0, 0.38);
			if (preset == "top")
				return QRectF(0.0, 0.0, 1.0, 0.25);
			if (preset == "center")
				return QRectF(0.15, 0.55, 0.70, 0.45);
			if (preset == "custom")
			{
				const double x = qBound(0.0, settings.value("settings/translate_region_x", 0.0).toDouble(), 0.95);
				const double y = qBound(0.0, settings.value("settings/translate_region_y", 0.0).toDouble(), 0.95);
				const double w = qBound(0.05, settings.value("settings/translate_region_w", 1.0).toDouble(), 1.0 - x);
				const double h = qBound(0.05, settings.value("settings/translate_region_h", 1.0).toDouble(), 1.0 - y);
				return QRectF(x, y, w, h);
			}
			return QRectF(0.0, 0.0, 1.0, 1.0);
		}
		void SetTranslateRegion(const QRectF &rect)
		{
			const QRectF bounded = rect.normalized().intersected(QRectF(0.0, 0.0, 1.0, 1.0));
			if (bounded.width() < 0.02 || bounded.height() < 0.02)
				return;
			settings.setValue("settings/translate_region_x", bounded.x());
			settings.setValue("settings/translate_region_y", bounded.y());
			settings.setValue("settings/translate_region_w", bounded.width());
			settings.setValue("settings/translate_region_h", bounded.height());
			SetTranslateRegionPreset(QStringLiteral("custom"));
		}
		// The translation engine: "google" (default, unchanged behaviour), "local" (downloaded
		// offline ONNX model) or "llm" (the user's OpenAI-compatible endpoint).
		QString GetTranslateEngine() const
		{
			const QString engine = settings.value("settings/translate_engine", "google").toString();
			return (engine == "local" || engine == "llm") ? engine : QStringLiteral("google");
		}
		void SetTranslateEngine(const QString &engine)
		{
			settings.setValue("settings/translate_engine",
				engine == "local" || engine == "llm" ? engine : QStringLiteral("google"));
		}
		// When the chosen engine fails, fall back to Google instead of showing nothing.
		bool GetTranslateFallback() const { return settings.value("settings/translate_fallback", true).toBool(); }
		void SetTranslateFallback(bool fallback) { settings.setValue("settings/translate_fallback", fallback); }
		QString GetTranslateLlmEndpoint() const
		{
			const QString url = settings.value("settings/translate_llm_endpoint", "https://api.openai.com/v1/chat/completions").toString();
			return url.isEmpty() ? QStringLiteral("https://api.openai.com/v1/chat/completions") : url;
		}
		void SetTranslateLlmEndpoint(const QString &url) { settings.setValue("settings/translate_llm_endpoint", url); }
		QString GetTranslateLlmModel() const { return settings.value("settings/translate_llm_model").toString(); }
		void SetTranslateLlmModel(const QString &model) { settings.setValue("settings/translate_llm_model", model); }
		// The LLM API key lives in the local settings file only; it never leaves this machine
		// except as the Authorization header to the endpoint above.
		QString GetTranslateLlmApiKey() const { return settings.value("settings/translate_llm_api_key").toString(); }
		void SetTranslateLlmApiKey(const QString &key) { settings.setValue("settings/translate_llm_api_key", key); }
		// Which engine reads the picture. "system" is the platform reader (Apple Vision on
		// macOS, nothing elsewhere); "vision" sends the frame to the vision model below,
		// which reads stylised game fonts the system reader gives up on and is the only
		// reader on Windows and Linux. Default stays "system": it is quicker and local.
		QString GetTranslateOcrEngine() const
		{
			const QString engine = settings.value("settings/translate_ocr_engine", "system").toString();
			return engine == "vision" ? engine : QStringLiteral("system");
		}
		void SetTranslateOcrEngine(const QString &engine)
		{
			settings.setValue("settings/translate_ocr_engine", engine == "vision" ? engine : QStringLiteral("system"));
		}
		// OpenRouter's free Nemotron VL by default: no card, and the model is good at OCR.
		// The endpoint is a plain OpenAI-compatible chat completions URL, so OpenCode Zen or
		// a local server can be used by pointing it somewhere else.
		QString GetTranslateOcrEndpoint() const
		{
			const QString url = settings.value("settings/translate_ocr_endpoint",
				"https://openrouter.ai/api/v1/chat/completions").toString().trimmed();
			return url.isEmpty() ? QStringLiteral("https://openrouter.ai/api/v1/chat/completions") : url;
		}
		void SetTranslateOcrEndpoint(const QString &url) { settings.setValue("settings/translate_ocr_endpoint", url.trimmed()); }
		QString GetTranslateOcrModel() const
		{
			const QString model = settings.value("settings/translate_ocr_model",
				"nvidia/nemotron-3.5-super-vl:free").toString().trimmed();
			return model.isEmpty() ? QStringLiteral("nvidia/nemotron-3.5-super-vl:free") : model;
		}
		void SetTranslateOcrModel(const QString &model) { settings.setValue("settings/translate_ocr_model", model.trimmed()); }
		QString GetTranslateOcrApiKey() const { return settings.value("settings/translate_ocr_api_key").toString(); }
		void SetTranslateOcrApiKey(const QString &key) { settings.setValue("settings/translate_ocr_api_key", key); }
		// Free tiers count requests per minute, so the vision reader is only asked every few
		// seconds; in between it hands the previous lines back.
		int GetTranslateOcrInterval() const
		{
			return qBound(1000, settings.value("settings/translate_ocr_interval", 3000).toInt(), 15000);
		}
		void SetTranslateOcrInterval(int ms) { settings.setValue("settings/translate_ocr_interval", qBound(1000, ms, 15000)); }
		// Optional glossary/instructions handed to the LLM engine (names, item terms).
		QString GetTranslateGlossary() const { return settings.value("settings/translate_glossary").toString(); }
		void SetTranslateGlossary(const QString &text) { settings.setValue("settings/translate_glossary", text); }
		// Base URL the offline models are downloaded from; empty disables downloading.
		QString GetTranslateModelBaseUrl() const { return settings.value("settings/translate_model_base_url").toString(); }
		void SetTranslateModelBaseUrl(const QString &url) { settings.setValue("settings/translate_model_base_url", url); }
		// Robz Play update notices: look for a newer release, and a release not to offer again
		bool GetUpdateCheck() const                 { return settings.value("settings/update_check", true).toBool(); }
		void SetUpdateCheck(bool enabled)           { settings.setValue("settings/update_check", enabled); }
		QString GetUpdateSkipVersion() const        { return settings.value("settings/update_skip_version").toString(); }
		void SetUpdateSkipVersion(const QString &v) { settings.setValue("settings/update_skip_version", v); }
		// Interface language: "en" (English, the default) or "tr"
		QString GetLanguage() const                { return settings.value("settings/language", "en").toString() == "tr" ? QStringLiteral("tr") : QStringLiteral("en"); }
		void SetLanguage(const QString &language)  { settings.setValue("settings/language", language == "tr" ? QStringLiteral("tr") : QStringLiteral("en")); }
		// Whether the user has chosen to join Robz Community on Discord. Until then,
		// the invitation is offered once every time Robz Play starts.
		bool GetCommunityJoined() const             { return settings.value("settings/community_joined", false).toBool(); }
		void SetCommunityJoined(bool joined)        { settings.setValue("settings/community_joined", joined); }
		// Picture sharpening: 0 off, 1 low, 2 medium, 3 high
		// Robz Play: sharpening on High and the FPS counter on by default
		int GetSharpening() const                  { return qBound(0, settings.value("settings/sharpening", 3).toInt(), 3); }
		void SetSharpening(int level)              { settings.setValue("settings/sharpening", qBound(0, level, 3)); }
		// Picture enhancement technology:
		//   0 = Off (Plain), 1 = Adaptive Sharpen, 2 = AMD FidelityFX CAS,
		//   3 = Cinema Vivid (CAS + Vibrance + Clarity), 4 = Ultra Crisp (FSRCNNX + CAS + Deband)
		// Off by default: every mode adds a full-screen shader pass, which on
		// integrated GPUs (Apple Silicon) eats into the 60 fps draw budget.
		int GetPictureEnhanceMode() const          { return qBound(0, settings.value("settings/picture_enhance_mode", 0).toInt(), 4); }
		void SetPictureEnhanceMode(int mode)       { settings.setValue("settings/picture_enhance_mode", qBound(0, mode, 4)); }
		// Color vibrance & clarity boost: 0 off, 1 subtle, 2 vivid
		int GetVibranceLevel() const               { return qBound(0, settings.value("settings/vibrance_level", 0).toInt(), 2); }
		void SetVibranceLevel(int level)           { settings.setValue("settings/vibrance_level", qBound(0, level, 2)); }
		// Debanding (smooths sky/shadow compression gradients): off by default,
		// it costs a multi-iteration full-screen pass; enable for banding-heavy streams.
		bool GetDebandQuickEnabled() const         { return settings.value("settings/deband_quick_enabled", false).toBool(); }
		void SetDebandQuickEnabled(bool enabled)   { settings.setValue("settings/deband_quick_enabled", enabled); }
		// First-class picture adjustments applied on every preset through libplacebo's
		// color_adjustment (the Custom-preset placebo sliders only affect the Custom preset).
		// Neutral defaults: brightness 0, contrast/saturation/gamma 1. While all four are
		// neutral the renderer leaves color_adjustment untouched, so the Custom placebo
		// adjustment keeps working; moving any slider here takes over.
		float GetImageBrightness() const           { return qBound(-1.0f, settings.value("settings/image_brightness", 0.0).toFloat(), 1.0f); }
		void SetImageBrightness(float value)       { settings.setValue("settings/image_brightness", value); }
		float GetImageContrast() const             { return qBound(0.0f, settings.value("settings/image_contrast", 1.0).toFloat(), 2.0f); }
		void SetImageContrast(float value)         { settings.setValue("settings/image_contrast", value); }
		float GetImageSaturation() const           { return qBound(0.0f, settings.value("settings/image_saturation", 1.0).toFloat(), 2.0f); }
		void SetImageSaturation(float value)       { settings.setValue("settings/image_saturation", value); }
		float GetImageGamma() const                { return qBound(0.25f, settings.value("settings/image_gamma", 1.0).toFloat(), 4.0f); }
		void SetImageGamma(float value)            { settings.setValue("settings/image_gamma", value); }
		// Maximum render resolution of the streamed picture only: the longest side of the
		// intermediate video render target in pixels. 0 = full native window pixel size.
		// Lower values (e.g. 1920, 1600, 1280) render the streamed picture smaller and
		// upscale it to the window, cutting the GPU cost of the video passes on a
		// 2560x1600 Retina display. The swapchain, the menus/settings and the whole app
		// UI always render at the full window size -- the cap never applies to them.
		int GetRenderMaxDimension() const          { return qBound(0, settings.value("settings/render_max_dimension", 0).toInt(), 8192); }
		void SetRenderMaxDimension(int pixels)     { settings.setValue("settings/render_max_dimension", qBound(0, pixels, 8192)); }
		// macOS AWDL / AirDrop Stutter Guard
		bool GetMacAwdlGuardEnabled() const        { return settings.value("settings/mac_awdl_guard", false).toBool(); }
		void SetMacAwdlGuardEnabled(bool enabled)  { settings.setValue("settings/mac_awdl_guard", enabled); }
		// macOS Vulkan / Metal ICD driver selection:
		//   "auto"        = Auto (KosmicKrisp if installed, else MoltenVK)
		//   "moltenvk"    = MoltenVK (Metal 3/4 via Khronos MoltenVK)
		//   "kosmickrisp" = KosmicKrisp (LunarG / Mesa Vulkan 1.4 -> Metal 4)
		//   "system"      = System Default (all installed ICDs / custom VK_DRIVER_FILES)
		QString GetMacVulkanDriver() const         { return settings.value("settings/mac_vulkan_driver", "auto").toString(); }
		void SetMacVulkanDriver(const QString &d)  { settings.setValue("settings/mac_vulkan_driver", d); }
		// MoltenVK Metal Argument Buffers (Metal 3+ fast path on Apple Silicon)
		bool GetMoltenVkArgBuffers() const         { return settings.value("settings/mvk_arg_buffers", true).toBool(); }
		void SetMoltenVkArgBuffers(bool enabled)   { settings.setValue("settings/mvk_arg_buffers", enabled); }
		bool GetShowFpsCounter() const             { return settings.value("settings/show_fps_counter", true).toBool(); }
		void SetShowFpsCounter(bool enabled)       { settings.setValue("settings/show_fps_counter", enabled); }
		// Which RIFE model frame generation runs: the name of a folder under the app's
		// models directory. Takes effect with the next stream.
		QString GetFrameGenModel() const
		{
			return settings.value("settings/framegen_model", "rife-v4.6").toString();
		}
		void SetFrameGenModel(const QString &name)
		{
			if(!name.isEmpty())
				settings.setValue("settings/framegen_model", name);
		}
		// Comparison view: the left half of the picture shows the real frames only (what the
		// console sends: 30 FPS for a 30 FPS game), the right half what frame generation makes
		bool GetFrameGenCompare() const             { return settings.value("settings/framegen_compare", false).toBool(); }
		void SetFrameGenCompare(bool enabled)       { settings.setValue("settings/framegen_compare", enabled); }

		bool GetShowStreamStats() const            { return settings.value("settings/show_stream_stats", false).toBool(); }
		void SetShowStreamStats(bool enabled)      { settings.setValue("settings/show_stream_stats", enabled); }

		bool GetStreamerMode() const		{ return settings.value("settings/streamer_mode", false).toBool(); }
		void SetStreamerMode(bool enabled)	{ settings.setValue("settings/streamer_mode", enabled); }

		bool GetButtonsByPosition() const 		{ return settings.value("settings/buttons_by_pos", false).toBool(); }
		void SetButtonsByPosition(bool enabled) { settings.setValue("settings/buttons_by_pos", enabled); }

		bool GetAllowJoystickBackgroundEvents() const { return settings.value("settings/allow_joystick_background_events", true).toBool(); }
		void SetAllowJoystickBackgroundEvents(bool enabled) { settings.setValue("settings/allow_joystick_background_events", enabled); }

		bool GetStartMicUnmuted() const          { return settings.value("settings/start_mic_unmuted", false).toBool(); }
		void SetStartMicUnmuted(bool unmuted) { return settings.setValue("settings/start_mic_unmuted", unmuted); }

#ifdef CHIAKI_GUI_ENABLE_STEAMDECK_NATIVE
		bool GetVerticalDeckEnabled() const       { return settings.value("settings/gyro_inverted", false).toBool(); }
		void SetVerticalDeckEnabled(bool enabled) { settings.setValue("settings/gyro_inverted", enabled); }

		bool GetSteamDeckHapticsEnabled() const   { return settings.value("settings/steamdeck_haptics", false).toBool(); }
		void SetSteamDeckHapticsEnabled(bool enabled) { settings.setValue("settings/steamdeck_haptics", enabled); }
#endif

		bool GetAutomaticConnect() const         { return settings.value("settings/automatic_connect", false).toBool(); }
		void SetAutomaticConnect(bool autoconnect)    { settings.setValue("settings/automatic_connect", autoconnect); }

		bool GetFullscreenDoubleClickEnabled() const	   { return settings.value("settings/fullscreen_doubleclick", false).toBool(); }
		void SetFullscreenDoubleClickEnabled(bool enabled) { settings.setValue("settings/fullscreen_doubleclick", enabled); }

		bool GetIDROnFECFailureEnabled() const	   { return settings.value("settings/idr_on_fec_failure", false).toBool(); }
		void SetIDROnFECFailureEnabled(bool enabled) { settings.setValue("settings/idr_on_fec_failure", enabled); }

		float GetHapticOverride() const 			{ return settings.value("settings/haptic_override", 1.0).toFloat(); }
		void SetHapticOverride(float override)	{ settings.setValue("settings/haptic_override", override); }

		ChiakiVideoResolutionPreset GetResolutionLocalPS4() const;
		ChiakiVideoResolutionPreset GetResolutionRemotePS4() const;
		ChiakiVideoResolutionPreset GetResolutionLocalPS5() const;
		ChiakiVideoResolutionPreset GetResolutionRemotePS5() const;
		void SetResolutionLocalPS4(ChiakiVideoResolutionPreset resolution);
		void SetResolutionRemotePS4(ChiakiVideoResolutionPreset resolution);
		void SetResolutionLocalPS5(ChiakiVideoResolutionPreset resolution);
		void SetResolutionRemotePS5(ChiakiVideoResolutionPreset resolution);

		/**
		 * @return 0 if set to "automatic"
		 */
		ChiakiVideoFPSPreset GetFPSLocalPS4() const;
		ChiakiVideoFPSPreset GetFPSRemotePS4() const;
		ChiakiVideoFPSPreset GetFPSLocalPS5() const;
		ChiakiVideoFPSPreset GetFPSRemotePS5() const;
		void SetFPSLocalPS4(ChiakiVideoFPSPreset fps);
		void SetFPSRemotePS4(ChiakiVideoFPSPreset fps);
		void SetFPSLocalPS5(ChiakiVideoFPSPreset fps);
		void SetFPSRemotePS5(ChiakiVideoFPSPreset fps);

		unsigned int GetBitrateLocalPS4() const;
		unsigned int GetBitrateRemotePS4() const;
		unsigned int GetBitrateLocalPS5() const;
		unsigned int GetBitrateRemotePS5() const;
		void SetBitrateLocalPS4(unsigned int bitrate);
		void SetBitrateRemotePS4(unsigned int bitrate);
		void SetBitrateLocalPS5(unsigned int bitrate);
		void SetBitrateRemotePS5(unsigned int bitrate);

		ChiakiCodec GetCodecPS4() const;
		ChiakiCodec GetCodecLocalPS5() const;
		ChiakiCodec GetCodecRemotePS5() const;
		void SetCodecPS4(ChiakiCodec codec);
		void SetCodecLocalPS5(ChiakiCodec codec);
		void SetCodecRemotePS5(ChiakiCodec codec);

		int GetDisplayTargetContrast() const;
		void SetDisplayTargetContrast(int contrast);

		int GetDisplayTargetPeak() const;
		void SetDisplayTargetPeak(int peak);

		int GetDisplayTargetTrc() const;
		void SetDisplayTargetTrc(int trc);

		int GetDisplayTargetPrim() const;
		void SetDisplayTargetPrim(int prim);

		Decoder GetDecoder() const;
		void SetDecoder(Decoder decoder);

		QString GetHardwareDecoder() const;
		void SetHardwareDecoder(const QString &hw_decoder);
		bool GetUseZeroCopy() const { return settings.value("settings/use_zero_copy", true).toBool(); }
		void SetUseZeroCopy(bool enabled) { settings.setValue("settings/use_zero_copy", enabled); }
		bool GetVulkanDeferredSwap() const { return settings.value("settings/vulkan_deferred_swap", false).toBool(); }
		void SetVulkanDeferredSwap(bool enabled) { settings.setValue("settings/vulkan_deferred_swap", enabled); }

		WindowType GetWindowType() const;
		void SetWindowType(WindowType type);

		uint GetCustomResolutionWidth() const;
		void SetCustomResolutionWidth(uint width);

		uint GetCustomResolutionHeight() const;
		void SetCustomResolutionHeight(uint length);

		PlaceboPreset GetPlaceboPreset() const;
		void SetPlaceboPreset(PlaceboPreset preset);

		RenderBackend GetRenderBackend() const;
		void SetRenderBackend(RenderBackend backend);
		// Set while Vulkan starts up and cleared once it has shown a frame, so a launch that
		// crashed inside the Vulkan driver or a Vulkan layer can be told apart on the next one
		bool GetVulkanStartupPending() const { return settings.value("settings/vulkan_startup_pending", false).toBool(); }
		void SetVulkanStartupPending(bool pending) { settings.setValue("settings/vulkan_startup_pending", pending); }
		// Robz Play: Vulkan starts cut short in a row, and the version that gave up on Vulkan
		int GetVulkanStartupFailures() const { return settings.value("settings/vulkan_startup_failures", 0).toInt(); }
		void SetVulkanStartupFailures(int failures) { settings.setValue("settings/vulkan_startup_failures", failures); }
		QString GetVulkanFallbackVersion() const { return settings.value("settings/vulkan_fallback_version").toString(); }
		void SetVulkanFallbackVersion(const QString &version)
		{
			if(version.isEmpty())
				settings.remove("settings/vulkan_fallback_version");
			else
				settings.setValue("settings/vulkan_fallback_version", version);
		}
		void Sync();

		float GetZoomFactor() const;
		void SetZoomFactor(float factor);

		float GetPacketLossReportedMax() const;
		void SetPacketLossReportedMax(float reported_max);

		RegisteredHost GetAutoConnectHost() const;
		void SetAutoConnectHost(const QByteArray &mac);

		int GetAudioVolume() const;
		void SetAudioVolume(int volume);

		unsigned int GetAudioBufferSizeDefault() const;

		/**
		 * @return 0 if set to "automatic"
		 */
		unsigned int GetAudioBufferSizeRaw() const;

		/**
		 * @return actual size to be used, default value if GetAudioBufferSizeRaw() would return 0
		 */
		unsigned int GetAudioBufferSize() const;
		void SetAudioBufferSize(unsigned int size);

		/**
		 * Audio buffer used while "Low Latency Mode" is active: 3840 bytes, which
		 * is 20 ms of 48 kHz stereo 16-bit audio.
		 */
		static constexpr unsigned int LowLatencyAudioBufferSize = 3840;

		/**
		 * Audio buffer size to restore when "Low Latency Mode" is turned off.
		 * @return 0 if no value has been saved
		 */
		unsigned int GetAudioBufferSizeSaved() const;
		void SetAudioBufferSizeSaved(unsigned int size);
		
		QString GetAudioOutDevice() const;
		void SetAudioOutDevice(QString device_name);

		QString GetAudioInDevice() const;
		void SetAudioInDevice(QString device_name);

		uint GetWifiDroppedNotif() const;
		void SetWifiDroppedNotif(uint percent);

		bool GetPortGuessingEnabled() const;
		void SetPortGuessingEnabled(bool enabled);
		int GetPortGuessCount() const;
		void SetPortGuessCount(int count);
		int GetPortGuessSocketCount() const;
		void SetPortGuessSocketCount(int count);

		QString GetPsnAuthToken() const;
		void SetPsnAuthToken(QString auth_token);

		QString GetPsnRefreshToken() const;
		void SetPsnRefreshToken(QString refresh_token);

		QString GetPsnAuthTokenExpiry() const;
		void SetPsnAuthTokenExpiry(QString expiry_date);

		QString GetCurrentProfile() const;
		void SetCurrentProfile(QString profile);

		bool GetKeyboardEnabled() const;
		void SetKeyboardEnabled(bool enabled);

		bool GetMouseTouchEnabled() const;
		void SetMouseTouchEnabled(bool enabled);

		bool GetDpadTouchEnabled() const;
		void SetDpadTouchEnabled(bool enabled);

		uint16_t GetDpadTouchIncrement() const;
		void SetDpadTouchIncrement(uint16_t increment);

		uint GetDpadTouchShortcut1() const;
		void SetDpadTouchShortcut1(uint button);

		uint GetDpadTouchShortcut2() const;
		void SetDpadTouchShortcut2(uint button);

		uint GetDpadTouchShortcut3() const;
		void SetDpadTouchShortcut3(uint button);

		uint GetDpadTouchShortcut4() const;
		void SetDpadTouchShortcut4(uint button);

		bool GetStreamMenuEnabled() const;
		void SetStreamMenuEnabled(bool enabled);

		uint GetStreamMenuShortcut1() const;
		void SetStreamMenuShortcut1(uint button);

		uint GetStreamMenuShortcut2() const;
		void SetStreamMenuShortcut2(uint button);

		uint GetStreamMenuShortcut3() const;
		void SetStreamMenuShortcut3(uint button);

		uint GetStreamMenuShortcut4() const;
		void SetStreamMenuShortcut4(uint button);

		void DeleteProfile(QString profile);

		QString GetPsnAccountId() const;
		void SetPsnAccountId(QString account_id);

		QString GetTimeFormat() const     { return time_format; }
		void ClearKeyMapping();

#if CHIAKI_GUI_ENABLE_SPEEX
		bool GetSpeechProcessingEnabled() const;
		int GetNoiseSuppressLevel() const;
		int GetEchoSuppressLevel() const;

		void SetSpeechProcessingEnabled(bool enabled);
		void SetNoiseSuppressLevel(int reduceby);
		void SetEchoSuppressLevel(int reduceby);
#endif

		ChiakiConnectVideoProfile GetVideoProfileLocalPS4();
		ChiakiConnectVideoProfile GetVideoProfileRemotePS4();
		ChiakiConnectVideoProfile GetVideoProfileLocalPS5();
		ChiakiConnectVideoProfile GetVideoProfileRemotePS5();

		DisconnectAction GetDisconnectAction();
		void SetDisconnectAction(DisconnectAction action);

		SuspendAction GetSuspendAction();
		void SetSuspendAction(SuspendAction action);

		PlaceboUpscaler GetPlaceboUpscaler() const;
		void SetPlaceboUpscaler(PlaceboUpscaler upscaler);

		PlaceboUpscaler GetPlaceboPlaneUpscaler() const;
		void SetPlaceboPlaneUpscaler(PlaceboUpscaler upscaler);
		
		PlaceboDownscaler GetPlaceboDownscaler() const;
		void SetPlaceboDownscaler(PlaceboDownscaler downscaler);

		PlaceboDownscaler GetPlaceboPlaneDownscaler() const;
		void SetPlaceboPlaneDownscaler(PlaceboDownscaler downscaler);

		PlaceboFrameMixer GetPlaceboFrameMixer() const;
		bool GetDirectFrameMapping() const { return settings.value("settings/direct_frame_mapping", true).toBool(); }
		void SetDirectFrameMapping(bool enabled) { settings.setValue("settings/direct_frame_mapping", enabled); }
		void SetPlaceboFrameMixer(PlaceboFrameMixer frame_mixer);

		bool GetPlaceboDeinterlaceEnabled() const;
		void SetPlaceboDeinterlaceEnabled(bool enabled);
		PlaceboDeinterlacePreset GetPlaceboDeinterlacePreset() const;
		void SetPlaceboDeinterlacePreset(PlaceboDeinterlacePreset preset);
		PlaceboDeinterlaceAlgorithm GetPlaceboDeinterlaceAlgorithm() const;
		void SetPlaceboDeinterlaceAlgorithm(PlaceboDeinterlaceAlgorithm algorithm);
		bool GetPlaceboDeinterlaceSkipSpatial() const;
		void SetPlaceboDeinterlaceSkipSpatial(bool skip);
		QString GetPlaceboDeinterlacePresetValue() const;
		QString GetPlaceboDeinterlaceAlgorithmValue() const;

		float GetPlaceboAntiringingStrength() const;
		void SetPlaceboAntiringingStrength(float strength);

		bool GetPlaceboDebandEnabled() const;
		void SetPlaceboDebandEnabled(bool enabled);

		PlaceboDebandPreset GetPlaceboDebandPreset() const;
		void SetPlaceboDebandPreset(PlaceboDebandPreset preset);

		int GetPlaceboDebandIterations() const;
		void SetPlaceboDebandIterations(int iterations);

		float GetPlaceboDebandThreshold() const;
		void SetPlaceboDebandThreshold(float threshold);

		float GetPlaceboDebandRadius() const;
		void SetPlaceboDebandRadius(float radius);
		
		float GetPlaceboDebandGrain() const;
		void SetPlaceboDebandGrain(float grain);
		
		bool GetPlaceboSigmoidEnabled() const;
		void SetPlaceboSigmoidEnabled(bool enabled);

		PlaceboSigmoidPreset GetPlaceboSigmoidPreset() const;
		void SetPlaceboSigmoidPreset(PlaceboSigmoidPreset preset);
		
		float GetPlaceboSigmoidCenter() const;
		void SetPlaceboSigmoidCenter(float center);

		float GetPlaceboSigmoidSlope() const;
		void SetPlaceboSigmoidSlope(float slope);

		bool GetPlaceboColorAdjustmentEnabled() const;
		void SetPlaceboColorAdjustmentEnabled(bool enabled);

		PlaceboColorAdjustmentPreset GetPlaceboColorAdjustmentPreset() const;
		void SetPlaceboColorAdjustmentPreset(PlaceboColorAdjustmentPreset preset);

		float GetPlaceboColorAdjustmentBrightness() const;
		void SetPlaceboColorAdjustmentBrightness(float brightness);

		float GetPlaceboColorAdjustmentContrast() const;
		void SetPlaceboColorAdjustmentContrast(float contrast);

		float GetPlaceboColorAdjustmentSaturation() const;
		void SetPlaceboColorAdjustmentSaturation(float saturation);

		float GetPlaceboColorAdjustmentHue() const;
		void SetPlaceboColorAdjustmentHue(float hue);

		float GetPlaceboColorAdjustmentGamma() const;
		void SetPlaceboColorAdjustmentGamma(float gamma);

		float GetPlaceboColorAdjustmentTemperature() const;
		void SetPlaceboColorAdjustmentTemperature(float temperature);

		bool GetPlaceboPeakDetectionEnabled() const;
		void SetPlaceboPeakDetectionEnabled(bool enabled);

		PlaceboPeakDetectionPreset GetPlaceboPeakDetectionPreset() const;
		void SetPlaceboPeakDetectionPreset(PlaceboPeakDetectionPreset preset);

		float GetPlaceboPeakDetectionPeakSmoothingPeriod() const;
		void SetPlaceboPeakDetectionPeakSmoothingPeriod(float period);

		float GetPlaceboPeakDetectionSceneThresholdLow() const;
		void SetPlaceboPeakDetectionSceneThresholdLow(float threshold_low);

		float GetPlaceboPeakDetectionSceneThresholdHigh() const;
		void SetPlaceboPeakDetectionSceneThresholdHigh(float threshold_high);

		float GetPlaceboPeakDetectionPeakPercentile() const;
		void SetPlaceboPeakDetectionPeakPercentile(float percentile);

		float GetPlaceboPeakDetectionBlackCutoff() const;
		void SetPlaceboPeakDetectionBlackCutoff(float cutoff);

		bool GetPlaceboPeakDetectionAllowDelayedPeak() const;
		void SetPlaceboPeakDetectionAllowDelayedPeak(bool allowed);

		bool GetPlaceboColorMappingEnabled() const;
		void SetPlaceboColorMappingEnabled(bool enabled);

		PlaceboColorMappingPreset GetPlaceboColorMappingPreset() const;
		void SetPlaceboColorMappingPreset(PlaceboColorMappingPreset preset);

		PlaceboGamutMappingFunction GetPlaceboGamutMappingFunction() const;
		void SetPlaceboGamutMappingFunction(PlaceboGamutMappingFunction function);

		float GetPlaceboGamutMappingPerceptualDeadzone() const;
		void SetPlaceboGamutMappingPerceptualDeadzone(float deadzone);

		float GetPlaceboGamutMappingPerceptualStrength() const;
		void SetPlaceboGamutMappingPerceptualStrength(float strength);

		float GetPlaceboGamutMappingColorimetricGamma() const;
		void SetPlaceboGamutMappingColorimetricGamma(float gamma);

		float GetPlaceboGamutMappingSoftClipKnee() const;
		void SetPlaceboGamutMappingSoftClipKnee(float knee);

		float GetPlaceboGamutMappingSoftClipDesat() const;
		void SetPlaceboGamutMappingSoftClipDesat(float strength);

		int GetPlaceboGamutMappingLut3dSizeI() const;
		void SetPlaceboGamutMappingLut3dSizeI(int size);

		int GetPlaceboGamutMappingLut3dSizeC() const;
		void SetPlaceboGamutMappingLut3dSizeC(int size);

		int GetPlaceboGamutMappingLut3dSizeH() const;
		void SetPlaceboGamutMappingLut3dSizeH(int size);

		bool GetPlaceboGamutMappingLut3dTricubicEnabled() const;
		void SetPlaceboGamutMappingLut3dTricubicEnabled(bool enabled);

		bool GetPlaceboGamutMappingGamutExpansionEnabled() const;
		void SetPlaceboGamutMappingGamutExpansionEnabled(bool enabled);

		PlaceboToneMappingFunction GetPlaceboToneMappingFunction() const;
		void SetPlaceboToneMappingFunction(PlaceboToneMappingFunction function);

		float GetPlaceboToneMappingKneeAdaptation() const;
		void SetPlaceboToneMappingKneeAdaptation(float knee);

		float GetPlaceboToneMappingKneeMinimum() const;
		void SetPlaceboToneMappingKneeMinimum(float knee);

		float GetPlaceboToneMappingKneeMaximum() const;
		void SetPlaceboToneMappingKneeMaximum(float knee);

		float GetPlaceboToneMappingKneeDefault() const;
		void SetPlaceboToneMappingKneeDefault(float knee);

		float GetPlaceboToneMappingKneeOffset() const;
		void SetPlaceboToneMappingKneeOffset(float knee);

		float GetPlaceboToneMappingSlopeTuning() const;
		void SetPlaceboToneMappingSlopeTuning(float slope);

		float GetPlaceboToneMappingSlopeOffset() const;
		void SetPlaceboToneMappingSlopeOffset(float offset);

		float GetPlaceboToneMappingSplineContrast() const;
		void SetPlaceboToneMappingSplineContrast(float contrast);

		float GetPlaceboToneMappingReinhardContrast() const;
		void SetPlaceboToneMappingReinhardContrast(float contrast);

		float GetPlaceboToneMappingLinearKnee() const;
		void SetPlaceboToneMappingLinearKnee(float knee);

		float GetPlaceboToneMappingExposure() const;
		void SetPlaceboToneMappingExposure(float exposure);

		bool GetPlaceboToneMappingInverseToneMappingEnabled() const;
		void SetPlaceboToneMappingInverseToneMappingEnabled(bool enabled);

		PlaceboToneMappingMetadata GetPlaceboToneMappingMetadata() const;
		void SetPlaceboToneMappingMetadata(PlaceboToneMappingMetadata function);

		int GetPlaceboToneMappingToneLutSize() const;
		void SetPlaceboToneMappingToneLutSize(int size);

		float GetPlaceboToneMappingContrastRecovery() const;
		void SetPlaceboToneMappingContrastRecovery(float recovery);

		float GetPlaceboToneMappingContrastSmoothness() const;
		void SetPlaceboToneMappingContrastSmoothness(float smoothness);

		void PlaceboSettingsApply();

		QList<RegisteredHost> GetRegisteredHosts() const			{ return registered_hosts.values(); }
		void AddRegisteredHost(const RegisteredHost &host);
		void RemoveRegisteredHost(const HostMAC &mac);
		bool GetRegisteredHostRegistered(const HostMAC &mac) const	{ return registered_hosts.contains(mac); }
		RegisteredHost GetRegisteredHost(const HostMAC &mac) const	{ return registered_hosts[mac]; }
		QList<HiddenHost> GetHiddenHosts() const 					{ return hidden_hosts.values(); }
		void AddHiddenHost(const HiddenHost &host);
		void RemoveHiddenHost(const HostMAC &mac);
		bool GetHiddenHostHidden(const HostMAC &mac) const			{ return hidden_hosts.contains(mac); }
		HiddenHost GetHiddenHost(const HostMAC &mac) const 			{ return hidden_hosts[mac]; }
		bool GetNicknameRegisteredHostRegistered(const QString &nickname) const { return nickname_registered_hosts.contains(nickname); }
		RegisteredHost GetNicknameRegisteredHost(const QString &nickname) const { return nickname_registered_hosts[nickname]; }
		size_t GetPS4RegisteredHostsRegistered() const { return ps4s_registered; }
		QList<QString> GetProfiles() const                          { return profiles; }

		QList<ManualHost> GetManualHosts() const 					{ return manual_hosts.values(); }
		int SetManualHost(const ManualHost &host);
		void RemoveManualHost(int id);
		bool GetManualHostExists(int id)							{ return manual_hosts.contains(id); }
		ManualHost GetManualHost(int id) const						{ return manual_hosts[id]; }

		QMap<QString, QString> GetControllerMappings() const		{ return controller_mappings; }
		void SetControllerMapping(const QString &vidpid, const QString &mapping);
		void RemoveControllerMapping(const QString &vidpid);

		static QString GetChiakiControllerButtonName(int);
		void SetControllerButtonMapping(int, Qt::Key);
		QMap<int, Qt::Key> GetControllerMapping();
		QMap<Qt::Key, int> GetControllerMappingForDecoding();

	signals:
		void RegisteredHostsUpdated();
		void HiddenHostsUpdated();
		void ManualHostsUpdated();
		void ControllerMappingsUpdated();
		void CurrentProfileChanged();
		void ProfilesUpdated();
		void PlaceboSettingsUpdated();
};

#endif // CHIAKI_SETTINGS_H
