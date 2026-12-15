# Plán: nativní Metal renderer v Robz Play

> Rozsah: `gui/src/qmlmainwindow.cpp`, `gui/src/qmlbackend.cpp`, `gui/include/settings.h`,
> `gui/src/main.cpp`, `gui/src/qmlsettings.cpp`, QML nastavení.
> Latence vstupu se v tomto plánu neřeší — ta je hotová zvlášť (viz konec dokumentu).

Stav: **schváleno, běží F1.** Hotové a ověřené je barevné jádro rendereru
(`gui/src/metal/`), které umí NV12 i P010 → RGB a škálování; test
`robzplay-metal-sim` ho ověřuje bez streamu. Zapojení do okna (Qt RHI + present)
ještě není.

---

## 1. Co je dnes v aplikaci

| Vrstva | Dnes | Soubor |
| --- | --- | --- |
| Volba backendu | `enum class RenderBackend { Vulkan, OpenGL }` | `gui/include/settings.h:71` |
| Surface okna | `QWindow::VulkanSurface` / `OpenGLSurface` | `gui/src/qmlmainwindow.cpp:5011` |
| Qt Quick scéna | `QQuickRenderControl` + `QQuickWindow`, RHI Vulkan nebo OpenGL | `gui/src/qmlmainwindow.cpp:5315-5335` |
| Video | libplacebo `pl_renderer` + `pl_swapchain`, scalery, HDR, LUT, frame mixer | `gui/src/qmlmainwindow.cpp:6799` (`render()`), `:7508` |
| Sdílení GPU | Qt Quick dostane *náš* Vulkan device (`QQuickGraphicsDevice::fromDeviceObjects`) a timeline semafor | `gui/src/qmlmainwindow.cpp:5322-5328` |
| macOS okno | plain `CAMetalLayer`, `QT_MTL_NO_TRANSACTION=1` (kvůli resize) | `gui/src/main.cpp:541` |
| Vulkan → Metal | MoltenVK nebo KosmicKrisp (Mesa Vulkan 1.4 → Metal 4) | `gui/src/main.cpp:545-600` |
| Metal už v projektu | RIFE frame gen přes MPSGraph / Metal compute | `robzfg/src/rife_metal.mm` |
| VideoToolbox textury | `AV_PIX_FMT_VIDEOTOOLBOX` → `CVPixelBuffer` | `gui/src/qmlbackend.cpp:928` |

**Klíčové omezení:** libplacebo Metal backend nemá (jen Vulkan, OpenGL, D3D11).
Nativní Metal tedy neznamená „přepnout driver“, ale **napsat novou prezentační
a škálovací cestu**. MoltenVK dnes dělá přesně to samé, jen o vrstvu překladu
a s kopiemi navíc.

---

## 2. Navržená architektura

`RenderBackend::Metal` jako třetí hodnota, na macOS výchozí po schválení.

```
VideoToolbox dekodér (CVPixelBuffer, NV12/P010)
        │  zero-copy
        ▼
CVMetalTextureCache  ──►  MTLTexture (Y, UV)
        │
        ▼
vlastní MSL pipeline (barevný převod, tone mapping, škálování)
        │  kreslí se do command bufferu, který vlastní Qt
        ▼
Qt Quick scéna (RHI Metal)  ──►  CAMetalLayer  ──►  displej
```

Proč do command bufferu Qt a ne do vlastního `CAMetalLayer`:

- Qt si device i frontu vytváří samo. Když si uděláme vlastní frontu, musíme
  řešit eventy a pořadí presentu proti UI (dnes to řeší timeline semafor
  `quick_sem` pro Vulkan).
- `QSGRendererInterface::Metal` dá přes `getResource()` `MetalDevice`,
  `MetalCommandQueue` i `MetalCommandBuffer`, takže UI i video jdou do jednoho
  passu — **žádná kopie, žádná synchronizace, žádný swapchain**.
- Odpadá i dnešní tanec s `QT_MTL_NO_TRANSACTION` a plain `CAMetalLayer`.

Cena: video se kreslí jako QSG node (video = „další item ve scéně“), takže
veškeré placebí filtry musí být v MSL. To je jádro celé práce.

---

## 3. Fáze

### F0 — kostra a fallback (≈1 den)

- `RenderBackend::Metal` do `settings.h`, `QmlSettings` property, validace
  indexu v `qmlsettings.cpp:1106`.
- QML: `Renderer Backend:` model na macOS `[Metal, Vulkan (MoltenVK/KosmicKrisp), OpenGL]`.
- Detekce: `MTLCreateSystemDefaultDevice()`, `supportsFamily:`, macOS 13+ pro MetalFX.
- Když cokoli chybí nebo selže → návrat na Vulkan s hláškou (vzor:
  `handleVulkanRendererFallback` / `handleVulkanDeviceLost`).
- Diagnostika: do stávajícího `[latency]` logu přidat `renderer=metal`.

### F1 — SDR obraz, direct mapping (≈3–5 dní)

Stav: **barevné jádro hotové a ověřené, zapojení do okna zbývá.**

- `gui/src/metal/metal_video_renderer.{h,mm}` — `robzmetal::VideoRenderer`:
  MSL pipeline (jeden velký trojúhelník, žádný vertex buffer), NV12 i P010,
  limited/full range, BT.709 i BT.601, `CVMetalTextureCache` pro zero-copy
  z `CVPixelBuffer`, planární fallback pro CPU snímky, `uv_scale` kvůli
  paddingu rovin, sRGB handling podle formátu cíle.
- `gui/tools/metal_video_sim.mm` + cíl `robzplay-metal-sim` ověří barvy
  i orientaci na čtyřech známých kvadrantech (bílá/červená/černá/zelená),
  a to pro CPU roviny, `420v` i `x420`:
  `cmake --build build --target robzplay-metal-sim && build/gui/robzplay-metal-sim /tmp/metal-video.png`
- Zbývá: `QQuickWindow::setGraphicsApi(QSGRendererInterface::Metal)`,
  vlastní `CAMetalLayer`/render target, kreslení do command bufferu Qt
  a předání `CVPixelBuffer` z `framegen`/dekodéru.
- Scheduling: prezentuj hned po dekódování (dnešní `direct_frame_mapping=true`
  chování), UI scéna se jen synchronizuje.
- **Co v F1 chybí:** placebí scalery (jen bilineární), LUT, frame mixer, HDR.

### F2 — HDR a tone mapping (≈2–3 dny)

- `CAMetalLayer.wantsExtendedDynamicRangeContent`, barevný prostor z HDR metadat.
- Tone mapping v MSL (Petrashko / naše presety), mapování `GetHdrToSdr()`.
- Rozšíření o `.cube` LUT: 3D textura + shader.

### F3 — kvalita škálování (≈2–4 dny)

Dvě cesty, rozhodnout předem:

1. **MetalFX spatial upscaler** (macOS 13+, Apple framework): mapování
   `Fast → bilinear`, `Default/HighQuality → MetalFX spatial`,
   `HighQualitySpatial → MetalFX spatial (quality)`. Nativní, rychlé, ale
   uzavřené a bez EWA Lanczos.
2. **Vlastní MSL EWA Lanczos / FSR**: plná kontrola, více práce a ladění.

Temporal upscaling nedává smysl — hra běží na konzoli, motion vectors nemáme.

### F4 — zbytek placeba (≈3–5 dní)

- Frame mixer (jen pokud se ukáže, že ho někdo reálně používá),
- dithering, gamut mapping, histogram/tonemap stats,
- shader cache (dnes `pl_cache`).

### F5 — frame gen a super resolution bez Vulkanu

`robzfg` už Metal compute používá. Cílem je, aby výstup RIFE šel přímo jako
`MTLTexture` do prezentační pipeline, bez cesty přes Vulkan a bez kopie.

---

## 4. Rizika a jak je řešit

| Riziko | Řešení |
| --- | --- |
| Qt si device vytváří samo | kreslit do Qt command bufferu (`QSGRendererInterface::Metal`), nevytvářet vlastní frontu |
| Resize lag (dnes obcházen `QT_MTL_NO_TRANSACTION`) | s Qt presentem problém mizí; ověřit na živém resize |
| MetalFX není na starších macOS / kartách | feature flag + fallback na bilineární MSL |
| Nelze vizuálně otestovat headless | ruční test na tvém Macu + `[latency]` logy a stats overlay |
| Regrese HDR | Metal backend zpočátku HDR odmítne a sám nabídne Vulkan |

---

## 5. Měření přínosu

V appce už existuje `[latency]` logování (`pl_queue_push`, `pl_swapchain_submit_frame`,
`swap_us`). Pro Metal doplnit:

- `mtl_encode_us`, `mtl_gpu_us`, `present_us`,
- počet snímků ve frontě (u direct mappingu má být 1),
- srovnání Vulkan vs Metal na stejném místě hry, 1080p a 4K, 60 a 120 Hz.

Reálné očekávání: úspora je hlavně v CPU režii (překlad Vulkan → Metal command
bufferů) a v jedné kopii framu. **Nečekat desítky ms** — řádově jednotky ms.
Výraznější přínos je v tom, že zmizí celá vrstva, která se může rozbít
(device lost, present mode fallback), a že HDR/VRR jde řešit přímo.

---

## 6. Odhad a rozhodovací body

- F0–F1: ~5–7 dní práce, použitelné pro SDR stream bez placebo featur.
- Plná parita (F2–F4): ~2–3 týdny.
- Rozhodnout:
  1. MetalFX, nebo vlastní MSL škálovače?
  2. Smí být Metal zpočátku bez HDR a LUT (s fallbackem na Vulkan)?
  3. Má se Metal stát výchozím na Apple Silicon po F2?

---

## 7. Co je hotové teď (latence, mimo tento plán)

- `gui/src/controllermanager.cpp`: poll timer je `Qt::PreciseTimer`
  (dřív coarse → macOS koalescence a jitter několika ms).
- `gui/src/controllermanager.cpp`: potvrzení uvolnění triggeru 24 ms → 12 ms
  (dvě až tři poll periody; drží ochranu proti vypadlému reportu, ale nedrží
  uvolnění o 24 ms).
- `gui/src/qml/SettingsDialog.qml`: **Low Latency Mode** — vypne V-Sync
  a frame generation, tedy dvě místa, která čekají na refresh displeje
  respektive na druhý reálný snímek.
