import QtQuick
import QtQuick.Shapes

// A line icon (Icons.js) in any color, so it follows the theme without an
// icon font or the SVG module. Arrows point the other way right to left.
// `duo` is a second path filled under the lines in a lighter shade of the
// same color: Windows 11's two-tone icons, in the Omarchy accent.
Item {
    id: icon
    property string path
    property string duo: ""
    property color color: "white"
    property color duoColor: Qt.rgba(color.r, color.g, color.b, 0.3)
    // Inside closed shapes (File Explorer's folders); none by default.
    property color fill: "transparent"
    property real size: 20
    property real lineWidth: 1.6
    property bool mirrorable: false

    implicitWidth: size
    implicitHeight: size

    Shape {
        width: 24
        height: 24
        scale: icon.size / 24
        transformOrigin: Item.TopLeft
        preferredRendererType: Shape.CurveRenderer
        transform: Scale {
            origin.x: 12
            xScale: icon.mirrorable && Qt.application.layoutDirection === Qt.RightToLeft ? -1 : 1
        }
        ShapePath {
            strokeWidth: -1
            strokeColor: "transparent"
            fillColor: icon.duo !== "" ? icon.duoColor : "transparent"
            PathSvg { path: icon.duo !== "" ? icon.duo : "M0 0" }
        }
        ShapePath {
            strokeColor: icon.color
            strokeWidth: icon.lineWidth
            fillColor: icon.fill
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin
            PathSvg { path: icon.path }
        }
    }
}
