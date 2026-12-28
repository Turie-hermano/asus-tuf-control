import QtQuick
import QtQuick.Layouts

Item {
    id: metric
    property string label: ""
    property string value: ""
    property real fraction: -1   // 0..1; <0 oculta a barra
    property color tone: "#ff7a1a"
    implicitHeight: 38
    implicitWidth: 220

    ColumnLayout {
        anchors.fill: parent
        spacing: 4
        RowLayout {
            Layout.fillWidth: true
            Text {
                text: metric.label
                color: "#9aa7b8"
                font.pixelSize: 12
                Layout.fillWidth: true
                elide: Text.ElideRight
            }
            Text {
                text: metric.value
                color: "#e8eef5"
                font.pixelSize: 12
                font.weight: Font.DemiBold
            }
        }
        Rectangle {
            visible: metric.fraction >= 0
            Layout.fillWidth: true
            Layout.preferredHeight: 5
            radius: 3
            color: "#1c2633"
            Rectangle {
                width: parent.width * Math.max(0, Math.min(1, metric.fraction))
                height: parent.height
                radius: 3
                color: metric.tone
            }
        }
    }
}
