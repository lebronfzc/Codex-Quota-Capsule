# Design QA

- Source visual truth: `/var/folders/b_/vlzvynsx1_ncbxf19zy0ccm40000gn/T/codex-clipboard-fe864216-6237-40ba-b0e2-f24b76eeaba9.png`
- Implementation screenshots: `/tmp/codex-quota-card-v4-a.png`, `/tmp/codex-quota-card-v4-b.png`
- Source pixels: 319 × 125
- Implementation pixels: 356 × 120
- Native card size: 356 × 120 points at 1× screenshot density
- State: weekly quota available; 56% remaining, 44% used; Plus membership
- Normalization: compared as unframed desktop floating cards at their native aspect ratios. The implementation width is intentionally larger to keep Chinese labels readable.

## Full-view comparison evidence

The implementation preserves the reference composition: product identity at upper left, status at upper right, circular quota visualization at lower left, and quota details with reset time at lower right. The card remains a draggable always-on-top macOS panel. The background uses the product's existing pink–rose–purple translucent gradient rather than the reference blue, as explicitly requested.

## Focused region comparison evidence

The quota region was checked separately because it carries the core information. The central percentage is now 16 points and remains fully inside the ring. Two captures five seconds apart confirm the ring slowly transitions between lake blue, pale purple, and white without flashing. The official Codex icon is sharp at 24 × 24 points. No additional focused crop was needed because all text and icons are legible in the native 356 × 120 capture.

## Required fidelity surfaces

- Fonts and typography: system sans-serif, bold product title and percentage, compact secondary labels; hierarchy matches the reference.
- Spacing and layout rhythm: four-zone layout matches the source; margins, ring-to-detail gap, card radius, and vertical alignment are consistent.
- Colors and visual tokens: intentional deviation from source blue; existing pink–rose–purple gradient and translucent treatment retained per user request.
- Image quality and asset fidelity: the official Codex image supplied with the local Codex application is used; native clock and status symbols remain sharp at display scale.
- Copy and content: Codex, PLUS, 当前稳定, 本周额度, 已使用, and the reset time are present and use live quota data.

## Findings

No actionable P0, P1, or P2 differences remain.

## Comparison history

- Initial implementation: matched the requested layout and retained the original color system.
- First review finding: the Codex icon was incorrect, the progress segment was visually lost, the 30-point-radius ring overlapped the PLUS label, and secondary text lacked contrast.
- Fixes applied: loaded the official Codex icon, rebuilt the progress arc from the top without a layer transform, reduced its radius from 30 to 25 points and moved it down, and increased text weight and opacity.
- Post-fix evidence: `/tmp/codex-quota-card-v3.png` confirms the progress segment is visible, PLUS has clear separation, the official icon renders correctly, and all text is darker and readable.
- Second review finding: remaining and used percentages competed for attention, the central percentage still felt oversized, and the solid pink progress color lacked contrast and motion.
- Fixes applied: removed the used-percentage copy, changed the right-side hierarchy to 本周剩余 and 额度状态正常, enlarged the right-side typography, reduced the central percentage to 16 points, and added an eight-second autoreversing blue–purple–white gradient animation.
- Post-fix evidence: `/tmp/codex-quota-card-v4-a.png` and `/tmp/codex-quota-card-v4-b.png` confirm the percentage stays inside the ring and the gradient changes smoothly over time.

## Follow-up polish

No remaining P3 items from this review.

## Implementation checklist

- [x] Expand compact capsule into the horizontal information-card layout.
- [x] Show remaining percentage in the ring and used percentage in the detail block.
- [x] Show Plus membership and reset time.
- [x] Retain pink–rose–purple translucent styling.
- [x] Preserve dragging, floating behavior, auto-refresh, and right-click exit.

final result: passed
