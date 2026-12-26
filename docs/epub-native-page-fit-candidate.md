# Native EPUB page-fit candidate (not enabled)
 
The legacy epub-v1 marker uses immutable 2,000-character logical sections. The
reader still opens the existing production renderer by default. Only a direct
widget test can opt into this native candidate, and only when the isolated
font host and KOSync are absent. This is not a new public reading-mode setting.

The candidate measures RenderParagraph line boxes in the actual viewport with
the effective TextScaler, side/top/bottom margins and chrome size. It plans
whole-line sheets, disables user vertical scrolling for supported sheets,
clips the body at the measured sheet boundary and jumps programmatically to
the next or previous sheet. The old logical section controller advances only
after the visual sheets finish. An unresolvable/oversized layout exposes an
explicit, readable scroll fallback in the candidate rather than hiding text.
Fallback completion requires a measured end of the actual scroll extent, and
an action-time guard rechecks it. Reentering pagination requires a verified
fallback-visible source line; if it cannot be resolved, the fallback remains.
The exact source-line anchor is retained while reflowing within the mounted
logical section; it is not written as an estimated visual page number.

Before enabling this feature:
- Validate the native widget integration and bit-for-bit source-anchor mapping
  (rendered UTF-16 to source paragraph/rune; list/indent/unstyled joins).
- Keep the old epub-v1 logical location as a downgrade fallback and add an
  attachment-scoped exact local marker with native/Web cleanup. Persist turns,
  not geometry changes. Verify reopen, orientation, scaling and both modes.
- Implement the separate continuous lazy flow across logical sections. The
  existing default remains a hybrid section reader, not this continuous mode.
- Integrate the KOSync manual position and isolated font host using equivalent
  measured geometry; preserve the original CSS/font rendering and account/
  attachment invalidation. No automatic PUT.
- Verify screen-reader/selection hit-testing at the clip boundary (the clipped
  native subtree retains its layout), extremely large glyphs, unsupported
  bidi/control marks, performance and physical Android/Web validation before
  any default changes. The native candidate currently measures the bounded
  section on demand; cache/invalidation and performance need evidence.
 
The fixture exercises EpubReadingPage directly with a synthetic long chapter,
real gestures, reflow and effective accessibility scale. The geometry harness
from the isolated reference e578602 is included separately. No CI result or
physical proof is claimed for this candidate.

Correction candidate after CI failures: the outer clip is explicitly repainted after programmatic scroll jumps; numerical tolerance is limited to 0.01 logical pixel, actual rendered glyph boxes provide the fallback anchor where hit-tested carets are ambiguous, and candidate-only chrome is constrained in very short viewports with independently reachable controls. The lazy geometry harness remeasures the same anchor after sliver layout corrections. No character-count page fit or production enablement was introduced. Run the full real-widget fixture again before any promotion; no result is claimed until the new CI passes.
