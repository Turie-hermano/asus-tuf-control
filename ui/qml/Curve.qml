import QtQuick

// Desenha as curvas R/G/B 8 bits de um perfil GameVisual (gamevisual/profiles/*.json).
Canvas {
    id: canvas
    property var profileData: null
    implicitHeight: 74
    implicitWidth: 220
    onProfileDataChanged: requestPaint()
    onPaint: {
        var ctx = getContext("2d");
        ctx.clearRect(0, 0, width, height);
        // fundo e grade
        ctx.fillStyle = "#0e141c";
        ctx.fillRect(0, 0, width, height);
        ctx.strokeStyle = "#223041";
        ctx.lineWidth = 1;
        for (var i = 1; i < 4; i++) {
            var gx = width * i / 4;
            var gy = height * i / 4;
            ctx.beginPath(); ctx.moveTo(gx, 0); ctx.lineTo(gx, height); ctx.stroke();
            ctx.beginPath(); ctx.moveTo(0, gy); ctx.lineTo(width, gy); ctx.stroke();
        }
        // identidade
        ctx.strokeStyle = "#33475e";
        ctx.setLineDash([3, 4]);
        ctx.beginPath(); ctx.moveTo(0, height); ctx.lineTo(width, 0); ctx.stroke();
        ctx.setLineDash([]);
        if (!profileData || !profileData.r) return;
        var channels = [["r", "#ff6b6b"], ["g", "#53d769"], ["b", "#5aa9ff"]];
        for (var c = 0; c < channels.length; c++) {
            var arr = profileData[channels[c][0]];
            ctx.strokeStyle = channels[c][1];
            ctx.lineWidth = 1.6;
            ctx.beginPath();
            for (var x = 0; x < 256; x++) {
                var px = x / 255 * width;
                var py = height - (arr[x] / 255) * height;
                if (x === 0) ctx.moveTo(px, py); else ctx.lineTo(px, py);
            }
            ctx.stroke();
        }
    }
}
