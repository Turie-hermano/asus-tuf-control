import QtQuick
import QtQuick.Controls as C

C.Button {
    id: btn
    property string variant: "ghost"   // primary | ghost | danger | quiet
    property string glyph: ""
    implicitHeight: 34
    implicitWidth: Math.max(90, contentText.implicitWidth + 28)
    font.pixelSize: 12
    font.weight: Font.DemiBold
    hoverEnabled: true
    opacity: enabled ? 1.0 : 0.45

    contentItem: Text {
        id: contentText
        text: (btn.glyph.length > 0 ? btn.glyph + "  " : "") + btn.text
        color: {
            if (btn.variant === "primary") return "#14100a"
            if (btn.variant === "danger") return "#ffd7d5"
            return "#dbe5ef"
        }
        font: btn.font
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        elide: Text.ElideRight
    }

    background: Rectangle {
        radius: 8
        color: {
            if (!btn.enabled) return "#1a212b"
            if (btn.variant === "primary") return btn.down ? "#e2660e" : (btn.hovered ? "#ff8f3a" : "#ff7a1a")
            if (btn.variant === "danger") return btn.down ? "#5a1d1b" : (btn.hovered ? "#4a1b1a" : "#351516")
            if (btn.variant === "quiet") return btn.hovered ? "#1b2430" : "transparent"
            return btn.down ? "#243040" : (btn.hovered ? "#1f2b3a" : "#1a2330")
        }
        border.width: btn.variant === "primary" ? 0 : 1
        border.color: btn.variant === "danger" ? "#7a2f2b" : (btn.hovered ? "#3a4c61" : "#2a3645")
    }
}
