# 盏 · Fill Design System (`DESIGN.md`)

> Single source of truth for **盏 · Fill** (macOS native SwiftUI app + static product website).
> Extracted directly from all six official design specification systems verified via live browser retrieval, with explicit selection and conflict resolution so zero competing systems clash.

---

## 1. Six-System Official Audit & Selection

All six official specifications were inspected directly from their canonical foundation pages:

| Official System | Source Page | Base Unit / Scale | Layout & Hierarchy Principle | Decision for Fill |
| :--- | :--- | :--- | :--- | :--- |
| **Apple HIG** | `developer.apple.com/design/human-interface-guidelines/layout` | Native macOS `pt` hierarchy & safe areas | Reading-order visual hierarchy, alignment/indentation, progressive disclosure, Liquid Glass differentiation for controls | **PRIMARY** (macOS native shell, toolbar, typography, progressive disclosure) |
| **IBM Carbon** | `carbondesignsystem.com/building-blocks/foundations/spacing/overview` | `2/4/8` tokens (`2, 4, 8, 12, 16, 24, 32, 40, 48, 64px`) + 12-col fluid grid | Mathematical spacing tokens govern both intra-component and inter-section rhythm | **SECONDARY (Spacing)** (strict token scale across SwiftUI & CSS) |
| **Material Design 3** | `m3.material.io/foundations/layout/canonical-examples/overview` | Breakpoints: Compact `<600`, Medium `600–839`, Expanded `>=840` | Canonical full-height **List-Detail** & **Supporting Pane** (~2/3 + ~1/3) scaffolds | **SECONDARY (Panes & Breakpoints)** (full-height split panes + web responsive classes) |
| **Ant Design** | `ant.design/docs/spec/layout` | Dynamic fluid canvas (`1280/1440/1920`) | Fix minimum outer margins, then dynamically scale main content area to fill available width & height | **ADOPTED RULE (Fluid Fill)** (no narrow artificial width caps leaving dead margins or bottom voids) |
| **Microsoft Fluent 2** | `fluent2.microsoft.design/layout` | `4px` base ramp (`2, 4, 6, 8, 10, 12, 16, 20, 24...56`) | Proximity & whitespace group items without excessive nested boxes | **PRINCIPLE ONLY** (adopted proximity-over-boxes; discarded `6/10/20/28/36` half-steps to avoid clashing with Carbon) |
| **Atlassian Design** | `atlassian.design/foundations/spacing` | `8px` base (`space.025` `2px` .. `space.1000` `80px`) | Strict token-only margins/padding | **DISCARDED SCALE** (redundant with Carbon's `2/4/8` scale) |

### Conflict Resolution Rules
1. **Spacing scale**: Strictly IBM Carbon `2 / 4 / 8 / 12 / 16 / 24 / 32 / 48 / 64` (never Fluent's `6 / 10 / 20 / 28 / 36`).
2. **Fluid full-bleed geometry**: Per Ant Design Dynamic Adaptation + Material Design 3 Canonical Panes, macOS workspace surfaces fill 100% of `(availableWidth × availableHeight)` inside Apple HIG outer safe margins (`20–28pt`) with zero narrow `1020pt` cap and zero dead bottom voids.
3. **1–2 Visual Layers Maximum**: Per Apple HIG Deference + Fluent 2 Proximity, never repeat the active toolbar tab name in a second masthead, never stack box-inside-box-inside-box, and never repeat the same metric across multiple cards on one screen.

---

## 2. Visual Direction: Flat Porcelain Utility

- **Surfaces**: Solid warm porcelain paper in Light mode (`#FBFAF6`) and deep neutral obsidian in Dark mode (`#151514`). Zero decorative gradients, zero stacked drop shadows, zero legacy 3D skeuomorphic bowls.
- **Depth**: Structural separation comes from **1px hairlines** and **subtle background tone steps** (`--bg` -> `--surface` -> `--surface-muted`), with Apple Liquid Glass reserved exclusively for floating interactive controls (native `NSToolbar` navigation rail and segmented controls).
- **Accent Discipline**: One signature celadon-indigo ceramic accent (`#1D3A4C` light / `#ECE9E0` dark) for primary CTAs and active states. Semantic status color appears **only** when quota is tight (`#A8621E` ochre) or exhausted (`#B43E2D` vermilion).

---

## 3. Immutable Design Tokens

### 3.1 Color Tokens

| Token | Light | Dark | Role |
| :--- | :--- | :--- | :--- |
| `--bg` | `#FBFAF6` | `#151514` | Page / window canvas |
| `--surface` | `#FFFFFF` | `#1C1C1A` | Primary flat container, cards |
| `--surface-muted` | `#F3F0E8` | `#232320` | Recessed tray, code strip, inactive pill track |
| `--ink` | `#191918` | `#F4F2EB` | Primary headings & figures |
| `--ink-secondary` | `#5B5953` | `#A6A39B` | Body prose & secondary metadata |
| `--ink-tertiary` | `#86837B` | `#7A7770` | Kickers, captions, inactive hints |
| `--accent` | `#1D3A4C` | `#ECE9E0` | Primary button fill, active segment, links |
| `--accent-ink` | `#FFFFFF` | `#151514` | Text/icon on `--accent` |
| `--border` | `rgba(25,25,24,0.09)` | `rgba(244,242,235,0.10)` | Standard 1px hairline |
| `--border-strong` | `rgba(25,25,24,0.16)` | `rgba(244,242,235,0.18)` | Hover/interactive 1px border |
| `--status-critical` | `#B43E2D` | `#E06C58` | Exhausted quota / read error notice |

### 3.2 Spacing Scale (IBM Carbon Strict Multiples)

| Token | Value | SwiftUI (`FillDesignTokens`) | Use |
| :--- | :--- | :--- | :--- |
| `--space-1` | `2px` | `space1` (`2pt`) | Hairline offset / micro-gap |
| `--space-2` | `4px` | `space2` (`4pt`) | Pill track inset, tight chip gap |
| `--space-3` | `8px` | `space3` (`8pt`) | Icon-to-label gap, compact stack |
| `--space-4` | `12px` | `space4` (`12pt`) | Form rows, compact section gap |
| `--space-5` | `16px` | `space5` (`16pt`) | Standard card padding & gutter |
| `--space-6` | `24px` | `space6` (`24pt`) | Container padding, outer margin |
| `--space-7` | `32px` | `space7` (`32pt`) | Sub-section separation |
| `--space-8` | `48px` | `space8` (`48pt`) | Major section vertical rhythm |
| `--space-9` | `64px` | `space9` (`64pt`) | Hero breathing room & chapter breaks |

### 3.3 Border Radius Scale

| Token | Value | Use |
| :--- | :--- | :--- |
| `--radius-sm` | `8px` | Inputs, code blocks, inline tags |
| `--radius-md` | `12px` | Inner screenshots, nested panels |
| `--radius-lg` | `16px` | Primary workspace panes & feature stages |
| `--radius-pill` | `999px` | Toolbar rail, buttons, segmented switchers |

### 3.4 Typography Hierarchy (Apple HIG + Editorial Serif Pairing)

- **Editorial Display / Section Headings**: `Charter, Georgia, "Songti SC", "STSong", serif`
- **UI & Reading Body**: `-apple-system, BlinkMacSystemFont, "SF Pro Text", "PingFang SC", sans-serif`
- **Tabular Figures & Code**: `font-variant-numeric: tabular-nums`; code uses `ui-monospace, "SF Mono", Menlo, monospace`.

### 3.5 Responsive Window Size Classes (Material Design 3)

| Class | Breakpoint | Columns & Rules |
| :--- | :--- | :--- |
| **Compact** | `< 600px` | Single column, `16px` outer margin, stacked CTAs, collapsible mobile nav |
| **Medium** | `600px – 839px` | `24px` outer margin, 2-column feature grid, full-width product stage |
| **Expanded** | `>= 840px` | Centered container `max-width: 980px`, `24px` margin, balanced 2-column rows |

---

## 4. Forbidden Practices & Validation

1. **Forbidden**: Arbitrary magic spacing numbers (`13px`, `19px`, `37px`), narrow artificial workspace width caps (`min(1020, width)`) leaving dead margins, `.fixedSize(vertical: true)` leaving bottom voids on main workspace panes, repeated page mastheads under the toolbar, or >3 inline action buttons per table row.
2. **Automated Check**: Run `python3 scripts/check_design_tokens.py` after any UI or website change.
3. **Mandatory Visual QA**: Capture and inspect real screenshots across Light, Dark, and Compact (`390px` / `860×620`) + Wide (`1120×720`) before shipping.
