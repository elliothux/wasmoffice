---
title: PPTX Presentations
description: PPTX theme and master inheritance, vector shapes, text box editing, slideshow playback, and static PDF export.
---

`pptx.wasm` handles theme inheritance, slide object models, text and transforms, hit-testing, and draw batches. Editing and slideshow modes reuse the same core and image resource cache.

## Core Capabilities

- **Slides & design**: Master and layout inheritance, add/reorder/hide slides, backgrounds, and theme styles.
- **Objects & content**: Text boxes, compound vector shapes, images, tables, and charts with local drag previews committed on release.
- **Playback & export**: Basic slideshow playback, static PDF export, and handout export.
- **Thumbnail updates**: Affected slide thumbnails refresh asynchronously during Worker idle time so editing stays responsive.

## Entrypoints

- React: `@wasmoffice/react/pptx` (`PptxEditor` / `mountEditor`)
- Vanilla Web: `@wasmoffice/pptx/web`
- Headless Worker: `@wasmoffice/pptx/headless` (`PptxWorkerSession`)
- Node.js: `@wasmoffice/node` (`Pptx`)

Try it live: [Product Pitch Deck Editor](/en/examples/pptx/product-pitch/).

## Current Boundaries

- Certain complex transitions, audio/video codecs, and legacy binary `.ppt` files are outside current scope.
