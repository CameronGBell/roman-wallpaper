// Settings page shown in "Configure Desktop and Wallpaper": pick which Roman image to show.
// Picking one and pressing Apply switches every screen to it and restarts the zoom.
import QtQuick
import QtQuick.Controls as QQC2
import QtQuick.Layouts
import org.kde.kirigami as Kirigami
import "catalog.js" as Catalog

ColumnLayout {
    id: page

    property string cfg_ImageId
    property string cfg_ImageIdDefault
    property real cfg_StartedAt
    property real cfg_StartedAtDefault

    spacing: Kirigami.Units.largeSpacing

    QQC2.Label {
        Layout.fillWidth: true
        wrapMode: Text.WordWrap
        text: "NASA Roman Space Telescope first images. The picture spans all screens, zooms in "
            + "slowly over 10 hours, then tours the image. A new pick downloads in the background "
            + "and streams from NASA until it's on disk."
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
