# MetaScope

A fast, native macOS app for inspecting and copying AI image generation metadata from **ComfyUI** and other popular generators — built with SwiftUI & AppKit in a dark obsidian theme.

## Supported Generators & Formats

- **ComfyUI**: Full API `prompt` graph traversal (including Flux `SamplerCustomAdvanced`, `BasicScheduler`, `FluxGuidance`, `CLIPTextEncodeFlux`, `CLIPTextEncodeSDXL`, `Power Lora Loader (rgthree)`, LoRA stackers, GGUF/UNET loaders, and UI `workflow` fallback) + searchable Node Inspector + one-click `.json` workflow export
- **AUTOMATIC1111 / Forge / reForge / SD.Next / Civitai Generator**: Prompts, negative prompts, `<lora:name:weight>`, hashes, Civitai resources, Hires fix, and extra parameters
- **NovelAI**: Standard PNG chunks, V4 base + character captions, and **Stealth PNG / RGB LSB** (`stealth_pnginfo`, `stealth_pngcomp`, `stealth_rgbinfo`, `stealth_rgbcomp`)
- **InvokeAI** (`invokeai_metadata` & `sd-metadata`)
- **SwarmUI** (`sui_image_params`)
- **Fooocus**
- **Draw Things**
- **Midjourney**
- **Containers**: PNG (`tEXt`, `zTXt`, `iTXt`, `eXIf`), JPEG (`COM`, `EXIF`, `XMP`), WebP (`EXIF`, `XMP`), HEIC, TIFF, GIF

## Ways to Open Images

- **Drop onto the Dock icon** (single image, multiple images, or an entire folder)
- **Finder → Right-click → Open With → MetaScope**
- **Drag & Drop** anywhere onto the MetaScope window
- **Paste (`⌘V` / `⇧⌘V`)** images or files copied in Finder (`⌘C` → `⌘V`)
- **Open Panel (`⌘O`)**

## One-Click Copy & Utilities

- Copy **Positive Prompt** (`⇧⌘C`), **Negative Prompt** (`⌃⌘C`), or **All Prompts**
- Click any **Model / LoRA** row to copy its filename, or **Copy All Models** (plus quick Civitai lookup)
- Click any **Generation Parameter** chip (Seed, Steps, CFG, Sampler, etc.) to copy its value, or **Copy All**
- Copy formatted **ComfyUI Prompt JSON**, **Workflow JSON**, or **Export `.json`** (`⌘E`)
- **Save Stripped Copy** (`⇧⌘S`) to export a clean PNG/JPEG with all AI metadata and stealth LSB data removed
- **Adjustable Text Size**: Press `⌘=` (or `⌘+`) to enlarge, `⌘-` to shrink, and `⌘0` to reset to 100% (saved automatically across launches)

## Build & Install

```bash
./scripts/build-app.sh
cp -R build/MetaScope.app /Applications/
open /Applications/MetaScope.app
```

Run tests:

```bash
swift test
```
