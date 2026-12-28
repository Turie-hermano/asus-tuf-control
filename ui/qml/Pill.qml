import QtQuick

Rectangle {
    id: pill
    property string label: ""
    property color tone: "#ff7a1a"
    implicitHeight: 24
    implicitWidth: labelText.implicitWidth + 18
    radius: 12
    color: Qt.rgba(tone.r, tone.g, tone.b, 0.14)
    border.color: Qt.rgba(tone.r, tone.g, tone.b, 0.38)
    border.width: 1
    Text {
        id: labelText
        anchors.centerIn: parent
        text: pill.label
        color: pill.tone
        font.pixelSize: 11
        font.weight: Font.DemiBold
    }
}
