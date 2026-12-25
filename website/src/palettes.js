// Theme palettes, copied from app/lib/theme/palettes.dart (each project's published colours).
// "vauleto" is the coral Material 3 scheme the app falls back to; "dynamic" is built from a wallpaper seed.

export const VAULETO = {
  light: { bg: "#fff8f6", card: "#f7e4e1", high: "#f1dedb", text: "#231918", muted: "#534341", outline: "#857370", primary: "#904a3f", secondary: "#775651", tertiary: "#705c2e" },
  dark: { bg: "#1a1110", card: "#322826", high: "#3d3230", text: "#f1dfdc", muted: "#d8c2be", outline: "#a08c89", primary: "#ffb4a8", secondary: "#e7bdb6", tertiary: "#dec48c" },
}

export const FAMILIES = [
  {
    "id": "catppuccin",
    "name": "Catppuccin",
    "light": {
      "bg": "#eff1f5",
      "card": "#e6e9ef",
      "high": "#dce0e8",
      "text": "#4c4f69",
      "muted": "#6c6f85",
      "outline": "#9ca0b0",
      "primary": "#8839ef",
      "secondary": "#1e66f5",
      "tertiary": "#179299"
    },
    "dark": {
      "bg": "#1e1e2e",
      "card": "#313244",
      "high": "#45475a",
      "text": "#cdd6f4",
      "muted": "#a6adc8",
      "outline": "#6c7086",
      "primary": "#cba6f7",
      "secondary": "#89b4fa",
      "tertiary": "#94e2d5"
    }
  },
  {
    "id": "dracula",
    "name": "Dracula",
    "light": {
      "bg": "#fffbeb",
      "card": "#f5f2de",
      "high": "#e9e6d4",
      "text": "#1f1f1f",
      "muted": "#635d97",
      "outline": "#9d99c0",
      "primary": "#644ac9",
      "secondary": "#a3144d",
      "tertiary": "#036a96"
    },
    "dark": {
      "bg": "#282a36",
      "card": "#343746",
      "high": "#44475a",
      "text": "#f8f8f2",
      "muted": "#bfbfd0",
      "outline": "#6272a4",
      "primary": "#bd93f9",
      "secondary": "#ff79c6",
      "tertiary": "#8be9fd"
    }
  },
  {
    "id": "gruvbox",
    "name": "Gruvbox",
    "light": {
      "bg": "#fbf1c7",
      "card": "#f2e5bc",
      "high": "#ebdbb2",
      "text": "#3c3836",
      "muted": "#7c6f64",
      "outline": "#bdae93",
      "primary": "#af3a03",
      "secondary": "#076678",
      "tertiary": "#427b58"
    },
    "dark": {
      "bg": "#282828",
      "card": "#3c3836",
      "high": "#504945",
      "text": "#ebdbb2",
      "muted": "#a89984",
      "outline": "#7c6f64",
      "primary": "#fe8019",
      "secondary": "#83a598",
      "tertiary": "#8ec07c"
    }
  },
  {
    "id": "nord",
    "name": "Nord",
    "light": {
      "bg": "#eceff4",
      "card": "#e5e9f0",
      "high": "#d8dee9",
      "text": "#2e3440",
      "muted": "#4c566a",
      "outline": "#9aa3b5",
      "primary": "#5e81ac",
      "secondary": "#81a1c1",
      "tertiary": "#8fbcbb"
    },
    "dark": {
      "bg": "#2e3440",
      "card": "#3b4252",
      "high": "#434c5e",
      "text": "#eceff4",
      "muted": "#d8dee9",
      "outline": "#616e88",
      "primary": "#88c0d0",
      "secondary": "#81a1c1",
      "tertiary": "#a3be8c"
    }
  },
  {
    "id": "tokyonight",
    "name": "Tokyo Night",
    "light": {
      "bg": "#e1e2e7",
      "card": "#ecedf1",
      "high": "#c4c8da",
      "text": "#3760bf",
      "muted": "#6172b0",
      "outline": "#848cb5",
      "primary": "#2e7de9",
      "secondary": "#9854f1",
      "tertiary": "#007197"
    },
    "dark": {
      "bg": "#1a1b26",
      "card": "#24283b",
      "high": "#292e42",
      "text": "#c0caf5",
      "muted": "#a9b1d6",
      "outline": "#565f89",
      "primary": "#7aa2f7",
      "secondary": "#bb9af7",
      "tertiary": "#7dcfff"
    }
  },
  {
    "id": "rosepine",
    "name": "Rosé Pine",
    "light": {
      "bg": "#faf4ed",
      "card": "#fffaf3",
      "high": "#f2e9e1",
      "text": "#575279",
      "muted": "#797593",
      "outline": "#9893a5",
      "primary": "#d7827e",
      "secondary": "#286983",
      "tertiary": "#907aa9"
    },
    "dark": {
      "bg": "#191724",
      "card": "#1f1d2e",
      "high": "#26233a",
      "text": "#e0def4",
      "muted": "#908caa",
      "outline": "#6e6a86",
      "primary": "#ebbcba",
      "secondary": "#9ccfd8",
      "tertiary": "#c4a7e7"
    }
  },
  {
    "id": "solarized",
    "name": "Solarized",
    "light": {
      "bg": "#fdf6e3",
      "card": "#f5efdc",
      "high": "#eee8d5",
      "text": "#586e75",
      "muted": "#657b83",
      "outline": "#93a1a1",
      "primary": "#268bd2",
      "secondary": "#6c71c4",
      "tertiary": "#2aa198"
    },
    "dark": {
      "bg": "#002b36",
      "card": "#073642",
      "high": "#0d3f4c",
      "text": "#93a1a1",
      "muted": "#839496",
      "outline": "#586e75",
      "primary": "#268bd2",
      "secondary": "#6c71c4",
      "tertiary": "#2aa198"
    }
  },
  {
    "id": "everforest",
    "name": "Everforest",
    "light": {
      "bg": "#fdf6e3",
      "card": "#f4f0d9",
      "high": "#efebd4",
      "text": "#5c6a72",
      "muted": "#829181",
      "outline": "#a6b0a0",
      "primary": "#8da101",
      "secondary": "#3a94c5",
      "tertiary": "#35a77c"
    },
    "dark": {
      "bg": "#2d353b",
      "card": "#343f44",
      "high": "#3d484d",
      "text": "#d3c6aa",
      "muted": "#9da9a0",
      "outline": "#859289",
      "primary": "#a7c080",
      "secondary": "#7fbbb3",
      "tertiary": "#83c092"
    }
  }
]
