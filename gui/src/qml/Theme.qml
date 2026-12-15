pragma Singleton
import QtQuick
import QtCore

// Kadence's design tokens — "Clean Daylight" (light) with its exact dark mirror
// ("Clean Dark"), from the Stitch redesign (projects/15781873849981657094).
// Set Theme.dark = true for the dark variant; every token below is bound to it, so
// the whole app re-skins at once. Layout, radii and type never change between modes.
//
// Light: warm white canvas #FAFAF7, white cards, hairlines #E8E6E1, solid black
// primary actions, PlayStation blue #2E6BFF sparingly.
// Dark:  canvas #111110, cards #1C1C1A, borders #2C2C29, primary actions invert to
// solid white with black text, accent #6B9BFF.
//
// Typefaces are loaded in main.cpp from gui/res/fonts (Manrope headings, Inter body,
// IBM Plex Mono figures — all OFL).
QtObject {
    id: root
    // false = Clean Daylight (light, default), true = Clean Dark; persisted
    property bool dark: false
    property Settings _persisted: Settings {
        category: "appearance"
        property alias darkMode: root.dark
    }

    // ------------------------------------------------------------------ colours
    readonly property color ink: dark ? "#111110" : "#FAFAF7"        // window canvas
    readonly property color ink2: dark ? "#262624" : "#F0EFEA"       // insets / track
    readonly property color panel: dark ? "#1C1C1A" : "#FFFFFF"      // cards
    readonly property color panel2: dark ? "#262624" : "#F0EFEA"     // selected / hover
    readonly property color sidebar: dark ? "#161615" : "#FFFFFF"    // sidebar surface
    readonly property color line: dark ? "#2C2C29" : "#E8E6E1"       // hairlines
    readonly property color line2: dark ? "#232321" : "#EFEEE9"      // faint hairlines
    readonly property color txt: dark ? "#F5F4F0" : "#111110"         // primary text
    readonly property color dim: dark ? "#A8A8A3" : "#6B6B66"         // secondary text
    readonly property color faint: dark ? "#73736E" : "#A3A39D"       // tertiary text

    // primary action colour: black on light, white on dark (and its hover/press)
    readonly property color accent: dark ? "#FFFFFF" : "#111110"
    readonly property color accentHover: dark ? "#EDEDEA" : "#2B2B28"
    readonly property color accentPressed: dark ? "#D9D9D4" : "#000000"
    readonly property color accentText: dark ? "#111110" : "#FFFFFF" // text on accent

    // sparing PlayStation blue, green success, amber warning, red danger
    readonly property color accentBlue: dark ? "#6B9BFF" : "#2E6BFF"
    readonly property color good: dark ? "#4ADE80" : "#16A34A"
    readonly property color warn: dark ? "#FBBF24" : "#D97706"
    readonly property color bad: dark ? "#F87171" : "#DC2626"

    // translucent variants, for shades over live video. In-game chrome follows the
    // mode: near-opaque white pills in light, near-opaque dark panels in dark.
    readonly property color shroud: dark ? "#B8000000" : "#40FFFFFF"
    readonly property color chip: dark ? "#EB1C1C1A" : "#E6FFFFFF"

    // ------------------------------------------------------------------ type
    readonly property string display: "Manrope"     // headings, sentence case
    readonly property string displayBlack: "Manrope"
    readonly property string body: "Inter"
    readonly property string mono: "IBM Plex Mono"

    // ------------------------------------------------------------------ shape
    // pill-first geometry: fields and buttons are fully rounded, cards 16-20px
    readonly property int radiusSmall: 10
    readonly property int radiusField: 999
    readonly property int radiusCard: 16
    readonly property int radiusPanel: 20
    readonly property int radiusDialog: 20

    // sidebar-first home geometry (248px text sidebar, 40px content gutter)
    readonly property int railWidth: 248
    readonly property int sidebarWidth: 248
    readonly property int contentLeft: 288
    readonly property int contentWidth: 1364

    function contentMarginX(windowWidth) {
        return 40
    }

    // ------------------------------------------------------------------ screen translation
    // One list for every language menu, so the settings and the in-stream panel can never
    // disagree. An empty source code means the language is detected from the picture.
    readonly property var translationLanguages: [
        { code: "cs", name: qsTr("Czech") },
        { code: "sk", name: qsTr("Slovak") },
        { code: "en", name: qsTr("English") },
        { code: "de", name: qsTr("German") },
        { code: "fr", name: qsTr("French") },
        { code: "es", name: qsTr("Spanish") },
        { code: "it", name: qsTr("Italian") },
        { code: "pl", name: qsTr("Polish") },
        { code: "ru", name: qsTr("Russian") },
        { code: "uk", name: qsTr("Ukrainian") },
        { code: "tr", name: qsTr("Turkish") },
        { code: "ja", name: qsTr("Japanese") },
        { code: "ko", name: qsTr("Korean") },
        { code: "zh", name: qsTr("Chinese") }
    ]

    // The name shown in the menus, or the code itself for a language the list does not know.
    function translationLanguageName(code) {
        for (let i = 0; i < translationLanguages.length; ++i) {
            if (translationLanguages[i].code === code)
                return translationLanguages[i].name;
        }
        return code;
    }

    // The index in translationLanguages, or -1. The source menu puts "Detect language" first,
    // so its current index is this plus one and an empty code means detect.
    function translationLanguageIndex(code) {
        for (let i = 0; i < translationLanguages.length; ++i) {
            if (translationLanguages[i].code === code)
                return i;
        }
        return -1;
    }
}
