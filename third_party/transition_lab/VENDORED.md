# transition_lab — ContainerTransformRoute

Source: [transition_lab 0.3.0](https://pub.dev/packages/transition_lab/versions/0.3.0),
`lib/src/container_transform_route.dart` and the container transform branch of
`lib/src/zoom_page_route.dart`. Copyright (c) 2026 RB105, MIT (see LICENSE).

This project ships only the container transform. The original `_SourcePageRoute`
and `_ZoomTransition` are specialized for this route. A local source resolver
supplies a rectangle in navigator coordinates and an optional image in place of
the global `ZoomSource` registry and duplicate widget tree. The host supplies
edge gesture progress instead of the built-in vertical pull, plus a surface
color and optional closing radius. The route exposes its open fraction so the
page behind it can follow the same animation. Keep the upstream durations,
curves, centered full-size reveal, backdrop, fallback and crossfade in sync
when updating this copy.
