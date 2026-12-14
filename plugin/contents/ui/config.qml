// Settings page shown in "Configure Desktop and Wallpaper": pick which Roman image to show.
// Picking one and pressing Apply switches every screen to it and restarts the zoom.
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import org.kde.kquickcontrols as KQuickControls
import "catalog.js" as Catalog

ColumnLayout {
    id: page

    property string cfg_ImageId
    property string cfg_ImageIdDefault
    property real cfg_StartedAt
    property real cfg_StartedAtDefault
    property real cfg_ZoomHours
    property real cfg_ZoomHoursDefault
    property bool cfg_ResetZoomOnUnlock
    property bool cfg_ResetZoomOnUnlockDefault
    property string cfg_FreezeKey
    property string cfg_FreezeKeyDefault
    property int cfg_DragButton
    property int cfg_DragButtonDefault
    property int cfg_DragModifier
    property int cfg_DragModifierDefault
    property bool cfg_ScrollZoom
    property bool cfg_ScrollZoomDefault
    property int cfg_ScrollModifier
    property int cfg_ScrollModifierDefault
    property int cfg_ManualHoldSeconds
    property int cfg_ManualHoldSecondsDefault
    property int cfg_IdleMode
    property int cfg_IdleModeDefault
    property bool cfg_KeepStill
    property bool cfg_KeepStillDefault
    property real cfg_SpinDegreesPerMinute
    property real cfg_SpinDegreesPerMinuteDefault
    property int cfg_IdleFps
    property int cfg_IdleFpsDefault
    property bool cfg_PauseWhenFullscreen
    property bool cfg_PauseWhenFullscreenDefault
    property bool cfg_ResumeWhereLeft
    property bool cfg_ResumeWhereLeftDefault
    property bool cfg_PauseWhenSteamVR
    property bool cfg_PauseWhenSteamVRDefault
    property bool cfg_PauseOnLowPower
    property bool cfg_PauseOnLowPowerDefault
    property int cfg_LowBatteryPercent
    property int cfg_LowBatteryPercentDefault
    property real cfg_SpinStartZoom
    property real cfg_SpinStartZoomDefault

    readonly property bool spinning: cfg_IdleMode === 1 && !cfg_KeepStill

    readonly property var modifiers: [
        { text: "no key", value: Qt.NoModifier }, { text: "Shift", value: Qt.ShiftModifier },
        { text: "Ctrl", value: Qt.ControlModifier }, { text: "Alt", value: Qt.AltModifier }]

    spacing: Kirigami.Units.largeSpacing

    QQC2.Label {
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        text: "NASA Roman Space Telescope first images. The picture spans all screens, zooms in "
            + "slowly, then tours the image. A new pick downloads in the background "
            + "and streams from NASA until it's on disk."
    }

    RowLayout {
        spacing: Kirigami.Units.smallSpacing
        QQC2.Label { text: "When idle:" }
        QQC2.ComboBox {
            id: modeBox
            model: ["Zoom in, then tour the image", "Spin about the image centre", "Keep still"]
            currentIndex: page.cfg_KeepStill ? 2 : page.cfg_IdleMode
            onActivated: index => {
                page.cfg_KeepStill = index === 2;
                if (index !== 2) page.cfg_IdleMode = index;    // Keep still holds the view of either mode
            }
        }
        QQC2.Label { text: "at"; visible: page.spinning }
        QQC2.SpinBox {
            id: spinSpeedBox
            visible: page.spinning
            from: 1; to: 600; stepSize: 1          // tenths of a degree per minute
            editable: true
            value: Math.round(page.cfg_SpinDegreesPerMinute * 10)
            onValueModified: page.cfg_SpinDegreesPerMinute = value / 10
            textFromValue: (v, locale) => (v / 10).toFixed(1) + "°/min"
            valueFromText: (text, locale) => Math.round((parseFloat(text) || 0.1) * 10)
        }
    }

    RowLayout {
        spacing: Kirigami.Units.smallSpacing
        visible: page.spinning
        QQC2.Label { text: "Start zoomed in:" }
        QQC2.SpinBox {
            id: startZoomBox
            from: 10; to: 80; stepSize: 1          // tenths
            editable: true
            value: Math.round(page.cfg_SpinStartZoom * 10)
            onValueModified: page.cfg_SpinStartZoom = value / 10
            textFromValue: (v, locale) => (v / 10).toFixed(1) + "×"
            valueFromText: (text, locale) => Math.round((parseFloat(text) || 1) * 10)
        }
        QQC2.Label {
            Layout.fillWidth: true
            opacity: 0.7
            wrapMode: Text.WordWrap
            text: "past the widest view that turns without showing the image's edge (1.0× = widest)."
        }
    }

    QQC2.Label {
        Layout.fillWidth: true
        visible: page.cfg_KeepStill
        opacity: 0.7
        wrapMode: Text.WordWrap
        text: "The picture stays exactly as it is. Scroll or drag on the empty desktop to choose the view; "
            + "it's kept after unlocking, logging in and restarting Plasma."
    }

    RowLayout {
        spacing: Kirigami.Units.smallSpacing
        visible: !page.cfg_KeepStill
        enabled: page.cfg_IdleMode === 0
        QQC2.Label { text: "Zoom in over:" }
        QQC2.SpinBox {
            id: zoomBox
            // half-hour steps: the box counts half hours, the setting is in hours
            from: 1            // 30 min
            to: 2 * 7 * 24     // a week
            stepSize: 1
            editable: true
            value: Math.round(page.cfg_ZoomHours * 2)
            onValueModified: page.cfg_ZoomHours = value / 2
            textFromValue: (v, locale) => {
                const h = Math.floor(v / 2), m = v % 2 ? "30" : "00";
                return h + ":" + m + " h";
            }
            valueFromText: (text, locale) => {   // "2:30" = 2 h 30 min, "2.5" = 2.5 h
                const m = String(text).trim().match(/^(\d+)(?:([:.,])(\d*))?/);
                if (!m) return value;
                let h = parseInt(m[1]);
                if (m[3]) h += m[2] === ":" ? parseInt(m[3]) / 60 : parseFloat("0." + m[3]);
                return Math.max(from, Math.min(to, Math.round(h * 2)));
            }
            validator: RegularExpressionValidator { regularExpression: /\s*\d{1,3}([:.,]\d{0,2})?\s*(h)?\s*/ }
        }
        QQC2.Label {
            Layout.fillWidth: true
            opacity: 0.7
            wrapMode: Text.WordWrap
            text: "from the whole image to full detail, from login or a new pick (the tour follows). "
                + "Applies to every screen."
        }
    }

    RowLayout {
        spacing: Kirigami.Units.smallSpacing
        visible: !page.cfg_KeepStill
        QQC2.Label { text: "Frame rate when not being scrolled or dragged:" }
        QQC2.ComboBox {
            id: fpsBox
            model: ["15 fps", "30 fps"]
            currentIndex: page.cfg_IdleFps <= 15 ? 0 : 1
            onActivated: index => page.cfg_IdleFps = index === 0 ? 15 : 30
        }
    }

    QQC2.CheckBox {
        id: pauseBox
        text: "Pause while a window is fullscreen on the main screen (a game, a video), downloads too"
        checked: page.cfg_PauseWhenFullscreen
        onToggled: page.cfg_PauseWhenFullscreen = checked
    }

    QQC2.CheckBox {
        text: "Hold still while SteamVR is running (downloads pause too)"
        checked: page.cfg_PauseWhenSteamVR
        onToggled: page.cfg_PauseWhenSteamVR = checked
    }
    RowLayout {
        spacing: Kirigami.Units.smallSpacing
        QQC2.CheckBox {
            id: lowPowerBox
            text: "Hold still when the battery is below"
            checked: page.cfg_PauseOnLowPower
            onToggled: page.cfg_PauseOnLowPower = checked
        }
        QQC2.SpinBox {
            id: lowBatteryBox
            enabled: page.cfg_PauseOnLowPower
            from: 1; to: 100; stepSize: 5
            editable: true
            value: page.cfg_LowBatteryPercent
            onValueModified: page.cfg_LowBatteryPercent = value
            textFromValue: (v, locale) => v + " %"
            valueFromText: (text, locale) => parseInt(text) || 20
        }
        QQC2.Label { text: "or power saver is on (downloads pause too)" }
    }

    QQC2.CheckBox {
        id: resumeBox
        visible: !page.cfg_KeepStill
        text: "Carry on from where it was: after unlocking, logging in or restarting Plasma"
        checked: page.cfg_ResumeWhereLeft
        onToggled: page.cfg_ResumeWhereLeft = checked
    }

    QQC2.CheckBox {
        id: resetBox
        visible: !page.cfg_KeepStill
        enabled: !page.cfg_ResumeWhereLeft
        text: "Start the zoom over each time the screen is unlocked"
        checked: page.cfg_ResetZoomOnUnlock
        onToggled: page.cfg_ResetZoomOnUnlock = checked
    }

    Kirigami.Separator { Layout.fillWidth: true }
    QQC2.Label { text: "Controls on the empty desktop"; font.bold: true }

    RowLayout {
        spacing: Kirigami.Units.smallSpacing
        QQC2.Label { text: "Move the picture by dragging with:" }
        QQC2.ComboBox {
            id: dragButtonBox
            textRole: "text"; valueRole: "value"
            model: [{ text: "Left button", value: Qt.LeftButton }, { text: "Middle button", value: Qt.MiddleButton },
                    { text: "Right button", value: Qt.RightButton }, { text: "Nothing (off)", value: Qt.NoButton }]
            currentIndex: model.findIndex(b => b.value === page.cfg_DragButton)
            onActivated: index => {
                page.cfg_DragButton = model[index].value;
                if (page.cfg_DragButton === Qt.RightButton && page.cfg_DragModifier === Qt.NoModifier)
                    page.cfg_DragModifier = Qt.ControlModifier;    // plain right click is the desktop's menu
            }
        }
        QQC2.Label { text: "holding"; visible: page.cfg_DragButton !== Qt.NoButton }
        QQC2.ComboBox {
            id: dragModifierBox
            visible: page.cfg_DragButton !== Qt.NoButton
            textRole: "text"; valueRole: "value"
            model: page.cfg_DragButton === Qt.RightButton ? page.modifiers.slice(1) : page.modifiers
            currentIndex: model.findIndex(m => m.value === page.cfg_DragModifier)
            onActivated: index => page.cfg_DragModifier = model[index].value
        }
    }

    RowLayout {
        spacing: Kirigami.Units.smallSpacing
        QQC2.CheckBox {
            text: "Zoom by scrolling, holding"
            checked: page.cfg_ScrollZoom
            onToggled: page.cfg_ScrollZoom = checked
        }
        QQC2.ComboBox {
            id: scrollModifierBox
            enabled: page.cfg_ScrollZoom
            textRole: "text"; valueRole: "value"
            model: page.modifiers
            currentIndex: model.findIndex(m => m.value === page.cfg_ScrollModifier)
            onActivated: index => page.cfg_ScrollModifier = model[index].value
        }
    }

    RowLayout {
        spacing: Kirigami.Units.smallSpacing
        QQC2.Label { text: "Freeze or unfreeze one screen's picture:" }
        KQuickControls.KeySequenceItem {
            id: freezeKeyItem
            modifierlessAllowed: true
            multiKeyShortcutsAllowed: false
            keySequence: page.cfg_FreezeKey
            onKeySequenceModified: page.cfg_FreezeKey = keySequence.toString()
        }
    }

    RowLayout {
        spacing: Kirigami.Units.smallSpacing
        visible: !page.cfg_KeepStill
        QQC2.Label { text: "After scrolling or dragging on the desktop, carry on zooming / touring after:" }
        QQC2.SpinBox {
            id: holdBox
            from: 0; to: 3600; stepSize: 5
            editable: true
            value: page.cfg_ManualHoldSeconds
            onValueModified: page.cfg_ManualHoldSeconds = value
            textFromValue: (v, locale) => v === 0 ? "next unlock" : v + " s"
            valueFromText: (text, locale) => /unlock/i.test(text) ? 0 : (parseInt(text) || 0)
        }
    }

    GridView {
        id: grid
        Layout.fillWidth: true
        Layout.preferredHeight: Math.ceil(count / Math.max(1, Math.floor(width / cellWidth))) * cellHeight
        cellWidth: Kirigami.Units.gridUnit * 14
        cellHeight: cellWidth * 0.62 + Kirigami.Units.gridUnit * 3
        interactive: false
        model: Catalog.images

        delegate: QQC2.ItemDelegate {
            id: card
            required property var modelData
            readonly property bool chosen: page.cfg_ImageId === modelData.id
            width: grid.cellWidth - Kirigami.Units.smallSpacing
            height: grid.cellHeight - Kirigami.Units.smallSpacing
            highlighted: chosen
            onClicked: {
                if (!chosen) {
                    page.cfg_ImageId = modelData.id;
                    page.cfg_StartedAt = Date.now();
                }
            }

            contentItem: ColumnLayout {
                spacing: Kirigami.Units.smallSpacing
                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    color: "black"
                    border.width: card.chosen ? 3 : 0
                    border.color: Kirigami.Theme.highlightColor
                    Image {
                        anchors.fill: parent
                        anchors.margins: parent.border.width
                        source: Qt.resolvedUrl("../" + card.modelData.thumb)
                        fillMode: Image.PreserveAspectCrop
                        asynchronous: true
                    }
                    Kirigami.Icon {
                        visible: card.chosen
                        source: "checkmark"
                        anchors { right: parent.right; top: parent.top; margins: Kirigami.Units.smallSpacing }
                        width: Kirigami.Units.iconSizes.medium; height: width
                    }
                }
                QQC2.Label {
                    Layout.fillWidth: true
                    text: card.modelData.title
                    font.bold: card.chosen
                    elide: Text.ElideRight
                }
                QQC2.Label {
                    Layout.fillWidth: true
                    opacity: 0.7
                    font: Kirigami.Theme.smallFont
                    text: (card.modelData.width * card.modelData.height / 1e9).toFixed(1) + " gigapixels"
                        + (card.modelData.rotation ? ", rotated " + card.modelData.rotation + "°" : "")
                }
            }
        }
    }

    Item { Layout.fillHeight: true }
}
