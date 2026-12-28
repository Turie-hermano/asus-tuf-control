import QtQuick
import QtQuick.Controls as C
import QtQuick.Layouts
import org.kde.kirigami as Kirigami

Rectangle {
    id: card
    property string title: ""
    property string subtitle: ""
    property color accent: "#ff7a1a"
    property string icon: ""
    default property alias content: body.data
    color: "#151b24"
    radius: 12
    border.color: "#232d3a"
    border.width: 1
    implicitHeight: body.implicitHeight + 32
    clip: false

    ColumnLayout {
        id: body
        anchors.left: parent.left
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: 16
        spacing: 10

        RowLayout {
            visible: card.title.length > 0
            Layout.fillWidth: true
            spacing: 8
            Rectangle {
                visible: card.icon.length > 0
                width: 28; height: 28; radius: 7
                color: Qt.rgba(card.accent.r, card.accent.g, card.accent.b, 0.14)
                Kirigami.Icon {
                    anchors.centerIn: parent
                    source: card.icon
                    implicitWidth: 17; implicitHeight: 17
                    color: card.accent
                }
            }
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 1
                Kirigami.Heading {
                    text: card.title
                    level: 4
                    color: "#e8eef5"
                    font.weight: Font.DemiBold
                }
                C.Label {
                    visible: card.subtitle.length > 0
                    text: card.subtitle
                    color: "#8794a5"
                    font.pixelSize: 11
                    wrapMode: Text.WordWrap
                    Layout.fillWidth: true
                }
            }
        }
    }
}
