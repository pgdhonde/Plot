/** @type {import('tailwindcss').Config} */
export default {
  content: ["./index.html", "./src/**/*.{js,ts,jsx,tsx}"],
  theme: {
    extend: {
      colors: {
        // Tijori brand palette — warm, trustworthy, "family vault"
        ink: {
          DEFAULT: "#1b1f2a",
          soft: "#3a4253",
          muted: "#6b7280",
        },
        canvas: "#f6f5f2",
        card: "#ffffff",
        // Four-layer accent colors
        kya: { DEFAULT: "#2563eb", soft: "#dbeafe", ink: "#1e40af" }, // What — blue
        karna: { DEFAULT: "#7c3aed", soft: "#ede9fe", ink: "#5b21b6" }, // Do — violet
        kaun: { DEFAULT: "#0d9488", soft: "#ccfbf1", ink: "#0f766e" }, // Who — teal
        kab: { DEFAULT: "#d97706", soft: "#fef3c7", ink: "#b45309" }, // When — amber
        brand: { DEFAULT: "#8b5e34", soft: "#f3ebe1", ink: "#5e3d1f" }, // vault bronze
        good: "#16a34a",
        warn: "#d97706",
        risk: "#dc2626",
      },
      fontFamily: {
        sans: ["Inter", "system-ui", "-apple-system", "Segoe UI", "sans-serif"],
      },
      boxShadow: {
        soft: "0 1px 2px rgba(16,24,40,.04), 0 1px 3px rgba(16,24,40,.06)",
        lift: "0 4px 12px rgba(16,24,40,.08)",
      },
      borderRadius: {
        xl2: "1.25rem",
      },
    },
  },
  plugins: [],
};
