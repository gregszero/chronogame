const LAYER_COLORS = {
  tap: [34, 211, 238],
  hint: [251, 191, 36],
  found: [52, 211, 153],
  stuck: [251, 113, 133],
}

export const HeatmapCanvas = {
  mounted() {
    this.canvas = this.el.querySelector("canvas")
    this.ctx = this.canvas.getContext("2d")
    this.image = null
    this.mapUrl = null
    this.payload = parseJSON(this.el.dataset.heatmap) || emptyPayload()
    this.hover = null
    this.handleEvent("heatmap:update", payload => this.setPayload(payload))
    this.canvas.addEventListener("mousemove", event => this.onMove(event))
    this.canvas.addEventListener("mouseleave", () => {
      this.hover = null
      this.draw()
    })
    this.resize()
    this.loadImage(this.payload.map_url)
    window.addEventListener("resize", this._onResize = () => this.resize())
  },

  destroyed() {
    window.removeEventListener("resize", this._onResize)
  },

  setPayload(payload) {
    this.payload = payload || emptyPayload()
    if (this.payload.map_url !== this.mapUrl) this.loadImage(this.payload.map_url)
    this.draw()
  },

  loadImage(url) {
    this.mapUrl = url || null
    this.image = null
    if (!url) {
      this.draw()
      return
    }
    const img = new Image()
    img.onload = () => {
      this.image = img
      this.draw()
    }
    img.src = url
  },

  resize() {
    const rect = this.canvas.getBoundingClientRect()
    const dpr = window.devicePixelRatio || 1
    const width = Math.max(320, Math.floor(rect.width * dpr))
    const height = Math.max(180, Math.floor((rect.height || rect.width * 0.6) * dpr))
    if (this.canvas.width !== width || this.canvas.height !== height) {
      this.canvas.width = width
      this.canvas.height = height
    }
    this.draw()
  },

  draw() {
    const ctx = this.ctx
    const w = this.canvas.width
    const h = this.canvas.height
    ctx.setTransform(1, 0, 0, 1, 0, 0)
    ctx.clearRect(0, 0, w, h)
    ctx.fillStyle = "#0b1224"
    ctx.fillRect(0, 0, w, h)

    const box = fitBox(this.payload.bounds, w, h)
    this.box = box

    if (this.image) {
      ctx.drawImage(this.image, box.x, box.y, box.w, box.h)
    } else {
      drawGrid(ctx, box, this.payload.cols, this.payload.rows)
    }

    const layers = this.payload.layers || {}
    const cells = this.payload.cells || []
    const maxWeight = Math.max(this.payload.max_weight || 0, 1)

    ;["tap", "hint", "found", "stuck"].forEach(kind => {
      if (layers[kind] === false) return
      cells.filter(cell => cell.kind === kind).forEach(cell => {
        drawCell(ctx, box, this.payload.cols, this.payload.rows, cell, maxWeight)
      })
    })

    if (this.hover) drawHover(ctx, box, this.payload, this.hover)
  },

  onMove(event) {
    if (!this.box) return
    const rect = this.canvas.getBoundingClientRect()
    const dpr = window.devicePixelRatio || 1
    const x = (event.clientX - rect.left) * dpr
    const y = (event.clientY - rect.top) * dpr
    const box = this.box
    if (x < box.x || y < box.y || x > box.x + box.w || y > box.y + box.h) {
      this.hover = null
      this.draw()
      return
    }
    const gx = Math.min(this.payload.cols - 1, Math.max(0, Math.floor(((x - box.x) / box.w) * this.payload.cols)))
    const gy = Math.min(this.payload.rows - 1, Math.max(0, Math.floor(((y - box.y) / box.h) * this.payload.rows)))
    this.hover = {gx, gy, x, y}
    this.draw()
  },
}

function emptyPayload() {
  return {
    bounds: {min_x: 0, min_y: 0, max_x: 1, max_y: 1},
    cols: 64,
    rows: 64,
    max_weight: 0,
    map_url: null,
    layers: {tap: true, hint: true, found: true, stuck: true},
    cells: [],
  }
}

function parseJSON(value) {
  try {
    return value ? JSON.parse(value) : null
  } catch (_e) {
    return null
  }
}

function fitBox(bounds, canvasW, canvasH) {
  const b = bounds || {min_x: 0, min_y: 0, max_x: 1, max_y: 1}
  const spanX = Math.max(b.max_x - b.min_x, 0.001)
  const spanY = Math.max(b.max_y - b.min_y, 0.001)
  const pad = 16
  const scale = Math.min((canvasW - pad * 2) / spanX, (canvasH - pad * 2) / spanY)
  const w = spanX * scale
  const h = spanY * scale
  return {x: (canvasW - w) / 2, y: (canvasH - h) / 2, w, h}
}

function drawGrid(ctx, box, cols, rows) {
  ctx.fillStyle = "#10182c"
  ctx.fillRect(box.x, box.y, box.w, box.h)
  ctx.strokeStyle = "rgba(148,163,184,0.28)"
  ctx.lineWidth = 1
  const stepX = box.w / Math.max(cols, 1)
  const stepY = box.h / Math.max(rows, 1)
  for (let i = 0; i <= cols; i++) {
    const x = box.x + i * stepX
    ctx.beginPath()
    ctx.moveTo(x, box.y)
    ctx.lineTo(x, box.y + box.h)
    ctx.stroke()
  }
  for (let j = 0; j <= rows; j++) {
    const y = box.y + j * stepY
    ctx.beginPath()
    ctx.moveTo(box.x, y)
    ctx.lineTo(box.x + box.w, y)
    ctx.stroke()
  }
}

function drawCell(ctx, box, cols, rows, cell, maxWeight) {
  const cw = box.w / cols
  const ch = box.h / rows
  const cx = box.x + (cell.gx + 0.5) * cw
  const cy = box.y + (cell.gy + 0.5) * ch
  const t = Math.min(1, (cell.weight || 0) / maxWeight)
  const radius = Math.max(cw, ch) * (0.55 + t * 0.9)
  const [r, g, b] = LAYER_COLORS[cell.kind] || LAYER_COLORS.tap
  const gradient = ctx.createRadialGradient(cx, cy, 0, cx, cy, radius)
  gradient.addColorStop(0, `rgba(${r},${g},${b},${0.18 + t * 0.55})`)
  gradient.addColorStop(1, `rgba(${r},${g},${b},0)`)
  ctx.fillStyle = gradient
  ctx.beginPath()
  ctx.arc(cx, cy, radius, 0, Math.PI * 2)
  ctx.fill()
}

function drawHover(ctx, box, payload, hover) {
  const cells = (payload.cells || []).filter(cell => cell.gx === hover.gx && cell.gy === hover.gy)
  if (cells.length === 0) return
  const lines = cells.map(cell => `${cell.kind}: ${Math.round(cell.weight * 10) / 10}`)
  const text = lines.join("  ")
  ctx.font = "12px ui-sans-serif, system-ui, sans-serif"
  const width = ctx.measureText(text).width + 16
  const x = Math.min(hover.x + 12, box.x + box.w - width)
  const y = Math.max(hover.y - 28, box.y + 8)
  ctx.fillStyle = "rgba(7,11,22,0.88)"
  ctx.fillRect(x, y, width, 22)
  ctx.fillStyle = "#e2e8f0"
  ctx.fillText(text, x + 8, y + 15)
}
