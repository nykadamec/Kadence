
set(CMAKE_INCLUDE_CURRENT_DIR ON)
set(CMAKE_AUTOMOC ON)
set(CMAKE_AUTORCC ON)

if(APPLE)
	enable_language(OBJCXX)
endif()

find_package(Qt6 REQUIRED COMPONENTS Core Gui Concurrent Svg Qml Quick Widgets Network)
if(Qt6_VERSION VERSION_GREATER_EQUAL "6.10.0")
	find_package(Qt6 REQUIRED COMPONENTS GuiPrivate)
endif()

find_package(Qt6 COMPONENTS WebEngineQuick)
find_package(Qt6 COMPONENTS DBus)

if(WIN32)
	add_definitions(-DWIN32_LEAN_AND_MEAN)
endif()

set(SOURCE_FILES
	include/exception.h
	src/main.cpp
	include/discoverymanager.h
	src/discoverymanager.cpp
	include/streamsession.h
	src/streamsession.cpp
	include/sessionlog.h
	src/sessionlog.cpp
	include/settings.h
	src/settings.cpp
	include/host.h
	src/host.cpp
	res/resources.qrc
	include/controllermanager.h
	src/controllermanager.cpp
	include/psnaccountid.h
	src/psnaccountid.cpp
	include/psntoken.h
	src/psntoken.cpp
	include/jsonrequester.h
	src/jsonrequester.cpp
	src/qml/qml.qrc
	include/qmlmainwindow.h
	src/qmlmainwindow.cpp
	include/qmlbackend.h
	src/qmlbackend.cpp
	include/qmlcontroller.h
	src/qmlcontroller.cpp
	include/qmlsettings.h
	src/qmlsettings.cpp
	include/qmlsvgprovider.h
	src/qmlsvgprovider.cpp
	include/systemdinhibit.h
	src/systemdinhibit.cpp
	include/framegen.h
	src/framegen.cpp
	include/ocrbackend.h
	include/gametranslation.h
	src/gametranslation.cpp
	include/translationbackend.h
	src/translationbackend.cpp
	src/translation_local.cpp
	include/robztranslator.h
	src/robztranslator.cpp
	include/updatechecker.h
	src/updatechecker.cpp
	)
set(RESOURCE_FILES "")

if(APPLE)
	list(APPEND RESOURCE_FILES "kadence.icns")
elseif(WIN32)
	configure_file(
		${CMAKE_CURRENT_SOURCE_DIR}/chiaking.rc.in
		${CMAKE_CURRENT_SOURCE_DIR}/chiaking.rc
		@ONLY)
	list(APPEND RESOURCE_FILES "chiaking.rc")
	# Kadence: rebuild the resource when the icon changes, not only when the .rc does
	set_source_files_properties(chiaking.rc PROPERTIES OBJECT_DEPENDS ${CMAKE_CURRENT_SOURCE_DIR}/kadence.ico)
endif()

if(CHIAKI_ENABLE_STEAMDECK_NATIVE AND LINUX)
	list(APPEND SOURCE_FILES
		include/sdinputcontext.h
		src/sdinputcontext.cpp
	)
endif()

if(APPLE)
	list(APPEND SOURCE_FILES
		include/macMicPermission.h
		src/macMicPermission.m
		include/macWakeSleep.h
		src/macWakeSleep.cpp
		# Robz Play: reading the stream's text with Apple Vision
		src/ocr_vision.mm
		include/macNetworkDiagnostics.h
		src/macNetworkDiagnostics.mm
	)
	set_source_files_properties(src/ocr_vision.mm PROPERTIES COMPILE_FLAGS "-fobjc-arc")
else()
	# Robz Play: no OCR backend for this platform yet, so switching the translation on says so
	list(APPEND SOURCE_FILES src/ocr_unsupported.cpp)
	if(WIN32)
		list(APPEND SOURCE_FILES
			include/windowsWakeSleep.h
			src/windowsWakeSleep.cpp
		)
	endif()
endif()

# Robz Play: reading the text with a vision model instead of the system engine. Built on
# every platform, because it is the only reader Windows and Linux have.
list(APPEND SOURCE_FILES src/ocr_vision_llm.cpp)

add_executable(chiaki WIN32
		${RESOURCE_FILES}
		${SOURCE_FILES}
)
target_include_directories(chiaki PRIVATE include)

add_library(placebo-libav-impl src/libav_impl.c)
target_link_libraries(placebo-libav-impl PkgConfig::LIBPLACEBO FFMPEG::avcodec FFMPEG::avutil FFMPEG::avformat)
target_link_libraries(chiaki PkgConfig::LIBPLACEBO placebo-libav-impl)

target_link_libraries(chiaki chiaki-lib)
# Robz Play: the translation converts the decoded frame to RGB before OCR
target_link_libraries(chiaki FFMPEG::avutil FFMPEG::swscale)
# Robz Play: offline translation model (ONNX Runtime + SentencePiece), opt-in because
# those libraries are not part of the regular build; without them the "local" engine
# reports itself unavailable and the Google fallback is used.
option(ROBZPLAY_ENABLE_LOCAL_TRANSLATE "Build the offline (ONNX) translation engine" OFF)
if(ROBZPLAY_ENABLE_LOCAL_TRANSLATE)
	find_package(onnxruntime REQUIRED)
	find_package(sentencepiece REQUIRED)
	# Homebrew's sentencepiece uses Abseil Status without re-exporting it, so link it here.
	find_package(absl REQUIRED)
	target_compile_definitions(chiaki PRIVATE ROBZPLAY_HAVE_LOCAL_TRANSLATE)
	target_link_libraries(chiaki onnxruntime::onnxruntime sentencepiece::sentencepiece absl::status)
endif()
if(NOT ROBZPLAY_ENABLE_FRAMEGEN)
	message(FATAL_ERROR "Robz Play GUI requires ROBZPLAY_ENABLE_FRAMEGEN=ON")
endif()
target_link_libraries(chiaki robzfg)
if(ROBZPLAY_ENABLE_SUPERRES)
	target_link_libraries(chiaki robzsr)
endif()
if(WIN32)
	target_link_libraries(chiaki winmm)
endif()
if(CHIAKI_ENABLE_CLI)
	add_definitions(-DCHIAKI_ENABLE_CLI)
	target_link_libraries(chiaki chiaki-cli-lib)
endif()

target_link_libraries(chiaki Qt::Core Qt::Gui Qt::GuiPrivate Qt::Concurrent Qt::Svg Qt::Qml Qt::Quick Qt::Widgets Qt::Network)
if (${Qt6DBus_FOUND} AND NOT WIN32)
	target_link_libraries(chiaki Qt::DBus)
if (NOT APPLE)
	target_compile_definitions(chiaki PRIVATE CHIAKI_HAVE_DBUS)
endif()
endif()
if (${Qt6WebEngineQuick_FOUND})
	target_link_libraries(chiaki Qt::WebEngineQuick)
	target_compile_definitions(chiaki PRIVATE CHIAKI_HAVE_WEBENGINE)
endif()
target_link_libraries(chiaki SDL2::SDL2)
if(CHIAKI_ENABLE_SPEEX)
  target_link_libraries(chiaki PkgConfig::SpeexDSP)
  target_compile_definitions(chiaki PRIVATE CHIAKI_GUI_ENABLE_SPEEX)
endif()
if(CHIAKI_GUI_ENABLE_SDL_GAMECONTROLLER)
	target_compile_definitions(chiaki PRIVATE CHIAKI_GUI_ENABLE_SDL_GAMECONTROLLER)
endif()
if(CHIAKI_ENABLE_SETSU)
	target_link_libraries(chiaki setsu)
	target_compile_definitions(chiaki PRIVATE CHIAKI_GUI_ENABLE_SETSU)
endif()
if(CHIAKI_ENABLE_STEAMDECK_NATIVE)
	target_link_libraries(chiaki sdeck)
	target_compile_definitions(chiaki PRIVATE QT_STATICPLUGIN CHIAKI_GUI_ENABLE_STEAMDECK_NATIVE)
endif()
if(CHIAKI_ENABLE_STEAM_SHORTCUT)
	target_link_libraries(chiaki cpp-steam-tools)
	target_compile_definitions(chiaki PRIVATE CHIAKI_GUI_ENABLE_STEAM_SHORTCUT)
endif()
if(NOT CHIAKI_ENABLE_FFMPEG_DECODER)
	message(FATAL_ERROR "Chiaki GUI requires CHIAKI_ENABLE_FFMPEG_DECODER=ON")
endif()
if(APPLE)
	target_link_libraries(chiaki "-framework AVFoundation" "-framework IOKit" "-framework CoreVideo"
		# Robz Play: reading the stream's text with Apple Vision
		"-framework Vision" "-framework CoreGraphics" "-framework Foundation"
		"-framework Security")
	set_target_properties(chiaki PROPERTIES
		BUILD_RPATH "@executable_path/../Frameworks;/opt/homebrew/lib"
		INSTALL_RPATH "@executable_path/../Frameworks;/opt/homebrew/lib")

	# Kadence: compile the Icon Composer source into Assets.car so macOS 26+ draws the
	# native Liquid Glass icon instead of adapting the legacy kadence.icns bitmap.
	find_program(KADENCE_XCRUN xcrun)
	set(KADENCE_ACTOOL "")
	if(KADENCE_XCRUN)
		execute_process(COMMAND "${KADENCE_XCRUN}" --find actool
			OUTPUT_VARIABLE KADENCE_ACTOOL
			OUTPUT_STRIP_TRAILING_WHITESPACE
			ERROR_QUIET
			RESULT_VARIABLE KADENCE_ACTOOL_RESULT)
		if(NOT KADENCE_ACTOOL_RESULT EQUAL 0)
			set(KADENCE_ACTOOL "")
		endif()
	endif()
	if(KADENCE_ACTOOL)
		set(KADENCE_ICON_SOURCE "${CMAKE_CURRENT_SOURCE_DIR}/AppIcon.icon")
		set(KADENCE_ICON_OUT "${CMAKE_CURRENT_BINARY_DIR}/KadenceIcon")
		add_custom_command(
			OUTPUT "${KADENCE_ICON_OUT}/Assets.car"
			COMMAND ${CMAKE_COMMAND} -E make_directory "${KADENCE_ICON_OUT}"
			COMMAND "${KADENCE_ACTOOL}" "${KADENCE_ICON_SOURCE}"
				--compile "${KADENCE_ICON_OUT}"
				--output-format human-readable-text --notices --warnings --errors
				--output-partial-info-plist "${KADENCE_ICON_OUT}/partial-info.plist"
				--app-icon AppIcon --include-all-app-icons
				--enable-on-demand-resources NO
				--development-region en --target-device mac
				--minimum-deployment-target 12.0 --platform macosx
			DEPENDS "${KADENCE_ICON_SOURCE}/icon.json" "${KADENCE_ICON_SOURCE}/Assets/k-mark.svg"
			COMMENT "Compiling the Kadence app icon with actool"
			VERBATIM)
		add_custom_target(kadence-appicon DEPENDS "${KADENCE_ICON_OUT}/Assets.car")
		add_dependencies(chiaki kadence-appicon)
		set(KADENCE_HAS_APPICON TRUE)
		# Both plist icon keys must name the same icon: macOS 26+ uses the
		# Assets.car (AppIcon), older systems fall back to this .icns.
		set(KADENCE_CF_ICON_FILE "AppIcon.icns")
	else()
		set(KADENCE_CF_ICON_FILE "kadence.icns")
		message(STATUS "actool not found; Kadence uses only the legacy kadence.icns icon")
	endif()
endif()

# set(CMAKE_CXX_FLAGS "${CMAKE_CXX_FLAGS} -fanalyzer")
set_target_properties(chiaki PROPERTIES
		OUTPUT_NAME "Kadence"
		MACOSX_BUNDLE TRUE
		MACOSX_BUNDLE_INFO_PLIST "${CMAKE_CURRENT_SOURCE_DIR}/MacOSXBundleInfo.plist.in"
		MACOSX_BUNDLE_BUNDLE_NAME "Kadence"
		MACOSX_BUNDLE_BUNDLE_VERSION ${ROBZPLAY_VERSION}
		MACOSX_BUNDLE_COPYRIGHT "Kadence / chiaki-ng (AGPLv3)"
		MACOSX_BUNDLE_GUI_IDENTIFIER "org.robzplay.RobzPlay"
		MACOSX_BUNDLE_ICON_FILE kadence.icns
		RESOURCE "${RESOURCE_FILES}")

install(TARGETS chiaki
		RUNTIME DESTINATION bin
		BUNDLE DESTINATION bin)

# Robz Play: every frame generation model travels with the app, so choosing another one in
# the settings needs no separate install. Any folder under robzfg/models with a
# flownet.param is offered by the settings (see QmlBackend::frameGenModels).
if(APPLE)
	# Models are data, so they live in Resources (not MacOS): codesign seals
	# MacOS as code-only, and data there keeps the bundle from verifying.
	# QmlBackend already searches ../Resources/models next to the executable.
	add_custom_command(TARGET chiaki POST_BUILD
		COMMAND ${CMAKE_COMMAND} -E rm -rf "$<TARGET_BUNDLE_CONTENT_DIR:chiaki>/MacOS/models"
		COMMAND ${CMAKE_COMMAND} -E copy_directory
			"${CMAKE_CURRENT_SOURCE_DIR}/../robzfg/models"
			"$<TARGET_BUNDLE_CONTENT_DIR:chiaki>/Resources/models"
		COMMENT "Copying frame generation models into the app")
	if(KADENCE_HAS_APPICON)
		add_custom_command(TARGET chiaki POST_BUILD
			COMMAND ${CMAKE_COMMAND} -E copy
				"${KADENCE_ICON_OUT}/Assets.car"
				"$<TARGET_BUNDLE_CONTENT_DIR:chiaki>/Resources/Assets.car"
			COMMENT "Copying the compiled Liquid Glass app icon into the app")
		add_custom_command(TARGET chiaki POST_BUILD
			COMMAND ${CMAKE_COMMAND} -E copy
				"${KADENCE_ICON_OUT}/AppIcon.icns"
				"$<TARGET_BUNDLE_CONTENT_DIR:chiaki>/Resources/AppIcon.icns"
			COMMENT "Copying the actool fallback .icns into the app")
	endif()
	# Assets.car (and the other copied resources) land in the bundle after
	# linking, so without re-signing they are outside the code signature and
	# iconservices ignores the catalog, stretching the legacy .icns instead.
	if(KADENCE_HAS_APPICON)
		# The compiled Assets.car + AppIcon.icns are the app icon; the legacy
		# kadence.icns copied as a resource would just be a second icon inside.
		add_custom_command(TARGET chiaki POST_BUILD
			COMMAND ${CMAKE_COMMAND} -E rm -f "$<TARGET_BUNDLE_CONTENT_DIR:chiaki>/Resources/kadence.icns"
			COMMENT "Removing the redundant legacy icon from the app")
	endif()
	find_program(KADENCE_CODESIGN codesign)
	if(KADENCE_CODESIGN)
		# Prefer a stable signing identity when it is in the keychain: with ad-hoc
		# signing every build changes the CDHash and macOS drops the Local Network
		# permission, so the console becomes unreachable (EPERM on TCP :9295).
		set(KADENCE_SIGN_IDENTITY "-")
		find_program(KADENCE_SECURITY security)
		if(KADENCE_SECURITY)
			execute_process(COMMAND "${KADENCE_SECURITY}" find-identity -v -p codesigning
				OUTPUT_VARIABLE KADENCE_IDENTITIES
				OUTPUT_STRIP_TRAILING_WHITESPACE
				ERROR_QUIET)
			if(KADENCE_IDENTITIES MATCHES "Developer ID Application")
				# Use the exact Developer ID identity line for notarizable builds.
				string(REGEX MATCH "[A-F0-9]{40} \"Developer ID Application[^\"]*\"" KADENCE_DEV_ID_LINE "${KADENCE_IDENTITIES}")
				if(KADENCE_DEV_ID_LINE)
					string(REGEX REPLACE "^[A-F0-9]{40} \"(.*)\"$" "\\1" KADENCE_SIGN_IDENTITY "${KADENCE_DEV_ID_LINE}")
				endif()
			elseif(KADENCE_IDENTITIES MATCHES "Kadence Dev")
				set(KADENCE_SIGN_IDENTITY "Kadence Dev")
			endif()
		endif()
		if(KADENCE_SIGN_IDENTITY STREQUAL "-")
			message(WARNING "No stable codesign identity found: falling back to ad-hoc signing, which can invalidate the macOS Local Network permission for PS5 discovery/connection")
		endif()
		add_custom_command(TARGET chiaki POST_BUILD
			COMMAND "${KADENCE_CODESIGN}" --force --sign "${KADENCE_SIGN_IDENTITY}"
				--entitlements "${CMAKE_CURRENT_SOURCE_DIR}/entitlements.xml"
				"$<TARGET_BUNDLE_DIR:chiaki>"
			COMMENT "Signing the Kadence app bundle")
	endif()
endif()
install(FILES chiaking.desktop DESTINATION share/applications)
install(FILES kadence.png DESTINATION share/icons/hicolor/512x512/apps)
install(FILES io.github.streetpea.Chiaki4deck.appdata.xml DESTINATION share/metainfo)

# Robz Play: replays a video file into the frame generation stage as if it were a live
# stream. Not built by default: cmake --build build --target robzplay-framegen-sim
add_executable(robzplay-framegen-sim EXCLUDE_FROM_ALL
	tools/framegen_sim.cpp
	include/framegen.h
	src/framegen.cpp)
target_include_directories(robzplay-framegen-sim PRIVATE include)
target_link_libraries(robzplay-framegen-sim chiaki-lib robzfg Qt::Core Qt::Gui FFMPEG::avcodec FFMPEG::avutil FFMPEG::avformat)
if(WIN32)
	target_link_libraries(robzplay-framegen-sim winmm)
endif()

# Robz Play: renders synthetic frames through the Metal video renderer and checks the
# colours it produces, so the colour pipeline can be verified without a stream.
# Not built by default: cmake --build build --target robzplay-metal-sim
if(APPLE)
	add_executable(robzplay-metal-sim EXCLUDE_FROM_ALL
		tools/metal_video_sim.mm
		src/metal/metal_video_renderer.h
		src/metal/metal_video_renderer.mm)
	target_include_directories(robzplay-metal-sim PRIVATE include src)
	target_link_libraries(robzplay-metal-sim Qt::Core Qt::Gui
		"-framework Metal" "-framework CoreVideo" "-framework Foundation")
	set_source_files_properties(tools/metal_video_sim.mm src/metal/metal_video_renderer.mm
		PROPERTIES COMPILE_FLAGS "-fobjc-arc")
endif()
