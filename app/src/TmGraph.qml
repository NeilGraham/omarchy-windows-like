import QtQuick

// A graph of the last minute, as Task Manager draws them: a frame in the
// device's color, a faint grid, the line, and under the first line a wash of
// the same color. The newest sample is at the right; a second series (what a
// disk wrote, what the network sent) is dashed. Values are 0 to 1.
Canvas {
    id: graph
    property var series: []
    // Drawn filled and darker under the first line: the kernel's part (Show kernel times).
    property var shade: []
    property color color: "white"
    property int samples: 60
    // The small ones in the list: no grid.
    property bool small: false

    onSeriesChanged: requestPaint()
    onShadeChanged: requestPaint()
    onColorChanged: requestPaint()
    onWidthChanged: requestPaint()
    onHeightChanged: requestPaint()
    onVisibleChanged: if (visible) requestPaint()

    onPaint: {
        const ctx = getContext("2d")
        const w = width, h = height
        ctx.reset()
        if (w <= 2 || h <= 2)
            return
        const tone = a => Qt.rgba(graph.color.r, graph.color.g, graph.color.b, a)

        if (!small) {
            ctx.strokeStyle = tone(0.14)
            ctx.lineWidth = 1
            ctx.beginPath()
            const columns = Math.max(4, Math.round(w / 90)), rows = Math.max(2, Math.min(10, Math.round(h / 34)))
            for (let i = 1; i < columns; ++i) {
                const x = Math.round(w * i / columns) + 0.5
                ctx.moveTo(x, 0)
                ctx.lineTo(x, h)
            }
            for (let i = 1; i < rows; ++i) {
                const y = Math.round(h * i / rows) + 0.5
                ctx.moveTo(0, y)
                ctx.lineTo(w, y)
            }
            ctx.stroke()
        }

        const kernel = shade || []
        if (kernel.length > 0) {
            const n = kernel.length, step = w / (samples - 1)
            const x = i => w - (n - 1 - i) * step
            const y = v => h - 1 - Math.max(0, Math.min(1, v)) * (h - 2)
            ctx.beginPath()
            ctx.moveTo(x(0), h)
            for (let i = 0; i < n; ++i)
                ctx.lineTo(x(i), y(kernel[i]))
            ctx.lineTo(x(n - 1), h)
            ctx.closePath()
            ctx.fillStyle = tone(0.4)
            ctx.fill()
        }

        const all = series || []
        for (let s = 0; s < all.length; ++s) {
            const values = all[s] || []
            const n = values.length
            if (n === 0)
                continue
            const step = w / (samples - 1)
            const x = i => w - (n - 1 - i) * step
            const y = v => h - 1 - Math.max(0, Math.min(1, v)) * (h - 2)
            const line = () => {
                ctx.beginPath()
                ctx.moveTo(x(0), y(values[0]))
                for (let i = 1; i < n; ++i)
                    ctx.lineTo(x(i), y(values[i]))
            }
            if (s === 0) {
                line()
                ctx.lineTo(x(n - 1), h)
                ctx.lineTo(x(0), h)
                ctx.closePath()
                ctx.fillStyle = tone(small ? 0.22 : 0.16)
                ctx.fill()
            }
            line()
            ctx.setLineDash(s === 0 ? [] : [4, 3])
            ctx.strokeStyle = tone(1)
            ctx.lineWidth = small ? 1 : 1.5
            ctx.stroke()
            ctx.setLineDash([])
        }

        ctx.strokeStyle = tone(small ? 0.7 : 0.9)
        ctx.lineWidth = 1
        ctx.strokeRect(0.5, 0.5, w - 1, h - 1)
    }
}
