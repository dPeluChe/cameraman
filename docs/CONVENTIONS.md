# Convenciones

Fuente única de las convenciones de código para cualquier contribuidor o agente.
`CLAUDE.md` y `CONTRIBUTING.md` apuntan aquí en vez de repetir reglas. La arquitectura
está en [DEV_ONBOARDING.md](DEV_ONBOARDING.md); la UI/colores en [UI_THEMING.md](UI_THEMING.md).

Módulos: `EngineKit/` (paquete, sin UI), `App/` (SwiftUI, paquete `Cameraman`),
`CameramanApp/` (proyecto Xcode que empaqueta la app) y `MCPServer/` (`cameraman-mcp`).

## Tamaño y estructura

- Máximo **400 líneas** por archivo Swift de producción. Antes de cruzarlo, divide por
  responsabilidad en extensiones `Tipo+Tema.swift` (ver `EditorModel+SegmentOps`,
  `PreviewComposition+StaticClips`, `ProjectStore+Merge`).
  CI lo comprueba con `scripts/check-file-size.sh`, que también puedes correr en local.
- Un archivo = una responsabilidad. Los tests no cuentan para el límite, pero también
  se dividen por tema.
- El código de `EngineKit` no usa `@MainActor` ni importa SwiftUI. Excepciones
  documentadas: `Motion/` y `Music/` (necesitan WebKit).
- La lógica va en `EngineKit`; `App/` solo presenta y orquesta. La UI es reemplazable.

## Sin duplicación

- Si una lógica o un patrón de UI aparece por segunda vez, extráelo y reutilízalo:
  helpers en `EngineKit/.../Shared/`, componentes de UI en `App/.../Theme/UIComponents.swift`
  (`SettingsSection`, `SheetHeader`, `EmptyStateView`).
- Lecturas de frames: siempre `FrameGrab`. Páginas web fuera de pantalla: `HeadlessPage`.
  No reimplementes lo que ya existe en `Shared/`.
- Colores y espaciados salen de `AppColor` y `DesignSystem` (`Spacing`, `Radius`,
  `.sectionCard()`, `.modalFrame()`). Nada de hex ni números mágicos en features.
- Comentarios: explican el porqué, nunca el qué.

## SwiftUI y renders

- No decodifiques imágenes, no leas disco, no ordenes ni filtres colecciones grandes en
  `body`. Calcula una vez por cambio y guarda el resultado; decodifica fuera del main actor
  (`ThumbnailCache`).
- Estado mínimo y local. Con `@Observable`, granularidad fina: separa el estado que cambia
  rápido (playhead, progreso, niveles de audio) del que cambia poco, para que solo se
  redibujen las vistas que lo leen.
- Pasa a cada vista solo los valores que necesita, no el modelo entero; así SwiftUI puede
  omitir vistas sin cambios. Extrae subvistas cuando una parte tiene su propio estado.
- Listas y timeline: identidad estable (`Identifiable`, nunca `id: \.self` sobre valores
  grandes). Sin trabajo en `init` de una vista; carga en `.task`.
- Mide antes de optimizar (`cameraman-bench`, ver `CLAUDE.md`; auditoría en
  [PERF_MEMORY_AUDIT_2026-10.md](PERF_MEMORY_AUDIT_2026-10.md)).

## Concurrencia (Swift 6)

- Estado mutable compartido → `actor` (`CaptureEngine`, `PreviewEngine`, `ThumbnailCache`,
  `AIService`). I/O con `async/await`.
- **Evita `@unchecked Sendable`.** Alternativas, en orden de preferencia:
  1. pasar tipos `Sendable` por valor (structs/enums inmutables);
  2. mover el estado a un `actor`;
  3. proteger el estado con `OSAllocatedUnfairLock` (o `Mutex`) dentro de un tipo
     `Sendable` real;
  4. construir el objeto no-`Sendable` dentro del closure que lo usa.
- Si un caso de verdad lo necesita (p. ej. callbacks de AVFoundation con colas propias),
  documenta junto a la declaración qué invariante lo hace seguro y qué cola o lock
  confina el estado. Una excepción sin esa nota no pasa revisión.
- `nonisolated(unsafe)` solo con un comentario que diga por qué.
- Sin `try!`, sin force unwrap ni optionals implícitos en código nuevo.
- Los errores usan `EngineKitError` con contexto (rutas, timestamps, drift) y distinguen
  recuperable de fatal para el sistema de jobs.

## Captura, cámara y video

Aplica a `AVAssetWriter`, `AVCaptureSession` y `ScreenCaptureKit` (`Capture/`).

- **Tras cada `append`** (`append(_:)` devuelve `Bool`), si es `false` revisa
  `writer.status` y `writer.error`, registra el fallo y detén esa pista. No ignores el
  resultado.
- **Tras `finishWriting`** revisa `status == .completed` y `error`. Un archivo sin
  `moov` no es una grabación: reporta el error, no declares éxito.
- Antes de `append`, comprueba `isReadyForMoreMediaData`; no bloquees la cola de captura.
- Maneja desconexión de dispositivo y errores de sesión
  (`AVCaptureSessionRuntimeError`, `wasInterrupted`, `SCStreamDelegate.didStopWithError`,
  cámara o micrófono desenchufados, cambio de pantalla).
- **La grabación principal no se pierde por un fallo secundario.** Si cae la cámara o el
  micrófono, la pantalla sigue y se finaliza cada pista por separado. Cada pista
  (`screen.mov`, `camera.mov`, `system_audio.m4a`, `mic_audio.m4a`) se cierra de forma
  independiente y deja un archivo válido.
- Si hay un fallo parcial, avisa al usuario y conserva lo grabado hasta ese punto.
- Toda ruta de parada (usuario, error, app cerrándose) pasa por el mismo camino de
  finalización.

## Tests

- La lógica pura (modelos, zoom, parsers, composición, loudness…) se prueba **sin
  hardware**: sin cámara, pantalla, permisos ni red. Inyecta dependencias para poder
  falsear las que tocan hardware.
- Los tests viven en `EngineKit/Tests/` y `App/Tests/` y usan `swift test`.
- CI solo corre las suites puras, listadas en el regex `--filter` del paso
  "Test (pure-logic suites)" de [`.github/workflows/ci.yml`](../.github/workflows/ci.yml).
  **Una suite nueva sin hardware se añade a ese regex en el mismo PR**; si no, nunca corre
  en CI. Las suites que dependen de hardware se corren localmente con `swift test`.
- Un bug corregido lleva un test que lo reproduce.

## Flujo de trabajo

- Todo cambio va por **PR**; no hay commits directos a `main`.
- El PR requiere CI en verde en los cuatro jobs: **Swift lint and file size**, **EngineKit build + test**,
  **App package build** (`App/`) y **macOS app build** (`CameramanApp`, Release).
- Antes de abrir el PR, corre localmente `swift build` y `swift test` en `EngineKit/`
  (y `swift build` en `App/` si tocaste UI).
- Commits pequeños y con mensaje que explique el porqué. Autor del repo:
  `antonio@dpeluche.dev`.
- Si el cambio altera comportamiento visible, actualiza `docs/CHANGELOG.md`. Los docs de
  feature no se crean cuando la feature ya está en el código (ver reglas en
  [README.md](README.md)).
- `make release` sube a Apple y reemplaza la app instalada: solo se corre cuando se pide.
