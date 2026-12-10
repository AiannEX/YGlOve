# psd.lua — Photoshop files in LÖVE

A single-file library for **LÖVE 11.x** that loads `.psd`/`.psb` files and draws them. You can toggle layers, edit the text of text layers, and swap images into layers.

```lua
local psd = require("psd")
local doc

function love.load()
  doc = psd.load("card.psd")

  doc:setText("Card Name", "Dark Magician", { fit = "squeeze", maxWidth = 400 })
  doc:solo("Attributes/DARK")        -- show this layer, hide its siblings
  doc:hide("Level 4")
  doc:show("Level 7")
  doc:setImage("Artwork Normal", love.graphics.newImage("art.png"))
end

function love.draw()
  doc:draw(0, 0)                     -- same arguments as love.graphics.draw
end
```

The document is composited on the GPU into a canvas. That only happens again when something changes, so `doc:draw` costs one texture draw per frame.

## Demo

`main.lua` is a viewer and editor. Run `love .` in this folder to open `sample.psd`. Drop another `.psd` onto the window to open it, or drop an image onto it to place it in the selected layer. Click checkboxes to toggle layers and click a text layer to edit it. F2 saves a PNG.

## Loading

| | |
|---|---|
| `psd.load(source, opts)` | `source`: a love.filesystem path, an absolute OS path, FileData, or raw file contents. `opts.merged = true` also loads the flattened image stored in the file (`doc:getMergedImage()`). |
| `doc.width`, `doc.height`, `doc.dpi` | Document size and resolution. |

## Finding layers

Names are matched exactly first, then case-insensitively. You can also use a path. Layer names that contain `/` still work, e.g. `"Text/Type/Ability"` is the layer `Type/Ability` inside the `Text` group.

| | |
|---|---|
| `doc:find(nameOrPathOrId)` | The first matching layer in Photoshop panel order (top first), or `nil`. |
| `doc:get(nameOrPathOrId)` | Same as `find`, but raises an error if nothing matches. |
| `doc:findAll(luaPattern)` | All layers whose name matches the pattern. |
| `doc:getLayers()`, `doc:eachLayer()` | Every layer and group, top-to-bottom. |
| `doc:getChildren()`, `layer:getChildren()` | Direct children, top first. |
| `doc:getTextLayers()` | All text layers. |
| `layer:find(query)` | Search inside a group. |
| `doc:printTree()` | Print the layer tree to the console. |

## Visibility and appearance

| | |
|---|---|
| `layer:setVisible(bool)`, `:show()`, `:hide()`, `:toggle()` | Change visibility. Also available on the document: `doc:show(name)`, `doc:hide(name)`, `doc:toggle(name)`, `doc:setVisible(name, bool)`. |
| `layer.visible`, `layer:isEffectivelyVisible()` | The layer's own flag, or visible including all parent groups. |
| `doc:solo(name)` | Show this layer and hide its siblings. Useful for "one of" groups like attributes, levels and frames. |
| `layer:setOpacity(0..1)`, `layer:setBlendMode("multiply")` | Change opacity or blend mode. |
| `layer:setMaskEnabled(bool)` | Turn the layer mask on or off. |

Layer fields: `name`, `kind` (`"pixel"`, `"text"`, `"group"`, `"fill"`, `"smartobject"`, `"adjustment"`), `x`, `y`, `width`, `height`, `opacity`, `fillOpacity`, `blendMode`, `clipping`, `parent`, `children`, `image`.

## Text layers

| | |
|---|---|
| `layer:setText(text, opts)` / `doc:setText(name, text, opts)` | Replace the text. Use `\n` for a new line. |
| `layer:getText()`, `layer:getOriginalText()` | The current text, or the text in the file. |
| `layer:resetText()` | Go back to Photoshop's original rendering. |
| `layer:setTextStyle{ font, size, color, align, hscale, vscale, tracking, leading, caps, fauxBold }` | Override the style. `size` and `leading` are in document pixels. `font` is a font name or a file path. |
| `layer:getTextStyle()` | The main style of the layer, in document pixels. Includes the text box. |

`opts` is remembered between `setText` calls:

- `fit = "squeeze"`: compress the text horizontally until it fits `maxWidth`. Use this for card names.
- `fit = "shrink"`: reduce the font size until the text fits `maxWidth`/`maxHeight`. For paragraph text this defaults to the text box. Use this for effect text.
- `maxWidth`, `maxHeight`: in document pixels.
- `minScale`: the smallest allowed shrink or squeeze factor. Default `0.25`.
- `runs`: how mixed styles carry over to new text. Text often has several style runs, like a big first letter followed by small caps. With `"auto"` (default), each new character takes the style of the nearest original character of the same kind (first letter of a word, other letter, digit, same punctuation, space). So `"[ Machine / Fusion / Effect ]"` keeps the look of `"[ BEAST-WARRIOR / XYZ / Effect ]"`. Other options are `"index"`, `"first"` and `"dominant"`.

**Rich text:** pass a table instead of a string. Segment `size` is in document pixels.

```lua
doc:setText("Effect", {
  "Once per turn: ",
  { text = "destroy", color = {0.8, 0, 0}, fauxBold = true },
  " 1 card.",
})
```

Until you edit a text layer, the library draws the pixels Photoshop rendered, so it looks exactly like Photoshop. After an edit, the text is rendered with LÖVE using the layer's settings: font, size, transform, alignment, tracking, horizontal and vertical scale, leading, all caps, small caps, superscript, baseline shift, the text box with justified wrapping, and per-character style runs.

### Fonts

Photoshop stores font names (PostScript names like `MatrixBook`), not font files. They're found like this:

1. Fonts you register yourself: `psd.setFont("MatrixBook", "fonts/MatrixBook.ttf")`, `psd.addFontFile(path)` or `psd.addFontDir(dir)`.
2. Any `.ttf`/`.otf` in a `fonts/` folder of your game. These are matched by their internal names, so file names don't matter.
3. The OS font folders. On Windows this includes per-user installed fonts. Turn this off with `psd.searchSystemFonts = false`.

`doc:getFonts()` lists every font a document uses and whether it was found. If a font is missing, the text falls back to `psd.fallbackFont` or LÖVE's default font, and a warning is printed. Ship the fonts in `fonts/` if your game runs on other computers.

## Images

| | |
|---|---|
| `layer:setImage(imageOrPath, fit, rect)` | Replace a layer's pixels with an image. `fit` is `"cover"` (default), `"contain"`, `"stretch"` or `"none"`. `rect = {x,y,w,h}` sets the area; it defaults to the layer's bounds. |
| `layer:resetImage()` | Restore the original pixels. |

## Layer effects

Supported: **drop shadow, outer glow, stroke (inside/center/outside), color overlay and gradient overlay**. Gradient overlays can be linear, radial, reflected, angle or diamond.

| | |
|---|---|
| `layer:getEffects()` | A list of `{ type, enabled, blendMode, opacity, color, size, ... }`. |
| `layer:setEffectsEnabled(bool)`, `layer:setEffectEnabled("stroke", bool)` | Turn all effects, or one effect, on or off. |
| `layer:setEffect("colorOverlay", { color = {1,0,0} })` | Change effect parameters. |

Inner shadow, inner glow, satin, bevel/emboss and pattern overlay are skipped, with a warning.

## Output

| | |
|---|---|
| `doc:draw(x, y, r, sx, sy, ...)` | Draw the composite. |
| `doc:getCanvas()` | The composite as a Canvas (straight alpha). |
| `doc:toImageData()`, `doc:savePNG("out.png")` | Export the composite. The PNG goes to the LÖVE save folder. |
| `doc:render()` | Force a re-composite now. |
| `doc:release()` | Free GPU memory. |

## What's supported

- PSD and PSB; 8- and 16-bit (32-bit is approximated); RGB, grayscale, CMYK, indexed and bitmap color; RAW, RLE and ZIP compression.
- Groups, including pass-through. Clipping masks. Layer masks on layers and groups. Opacity and fill opacity.
- All 27 Photoshop blend modes, done in a shader.
- Adjustment layers are ignored, because they don't contain pixels.
- Smart objects are drawn from their stored pixels.

Unedited files match Photoshop's own flattened image. With `sample.psd`, the average difference is under 1/255 per channel.
