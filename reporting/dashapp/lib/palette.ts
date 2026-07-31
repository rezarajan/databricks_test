/**
 * Validated chart palette (see the dataviz skill's references/palette.md —
 * fixed hue order, worst adjacent CVD ΔE 24.2 light / 10.3 dark). Series
 * color is assigned by fixed slot order and never re-cycled when a filter
 * changes the visible series count, so an entity keeps its color across
 * filter changes.
 */
export const CATEGORICAL = {
  light: ["#2a78d6", "#1baf7a", "#eda100", "#008300", "#4a3aa7", "#e34948", "#e87ba4", "#eb6834"],
  dark: ["#3987e5", "#199e70", "#c98500", "#008300", "#9085e9", "#e66767", "#d55181", "#d95926"],
} as const;

export const STATUS = {
  good: "#0ca30c",
  warning: "#fab219",
  serious: "#ec835a",
  critical: "#d03b3b",
} as const;

/** Single-hue sequential ramp (blue), light -> dark, for magnitude encodings. */
export const SEQUENTIAL_BLUE = [
  "#cde2fb",
  "#9ec5f4",
  "#5598e7",
  "#2a78d6",
  "#1c5cab",
  "#104281",
] as const;

export const CHART_CHROME = {
  light: {
    surface: "#fcfcfb",
    primaryInk: "#0b0b0b",
    secondaryInk: "#52514e",
    mutedInk: "#898781",
    gridline: "#e1e0d9",
    axis: "#c3c2b7",
  },
  dark: {
    surface: "#1a1a19",
    primaryInk: "#ffffff",
    secondaryInk: "#c3c2b7",
    mutedInk: "#898781",
    gridline: "#2c2c2a",
    axis: "#383835",
  },
} as const;

export function seriesColor(index: number, dark: boolean): string {
  const set = dark ? CATEGORICAL.dark : CATEGORICAL.light;
  return set[index % set.length]!;
}
