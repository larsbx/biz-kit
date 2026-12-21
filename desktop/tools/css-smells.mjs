// Generic-UI CSS smells, reported as review prompts, never as failures
// (.agents/skills/motivated-interfaces/SKILL.md, "Review prompts").
// A hit asks "what does this encode?"; a justified one stays.

const decl = (body, prop) =>
  [...body.matchAll(new RegExp(`(?:^|;|\\s)(${prop})\\s*:\\s*([^;]+)`, "gi"))].map((m) => m[2].trim());

const px = (v) => [...v.matchAll(/(-?\d*\.?\d+)px/g)].map((m) => Number(m[1]));

// Split on top-level commas only: rgba(0,0,0,.1) stays whole.
const layers = (v) => v.split(/,(?![^(]*\))/);

const lengths = (layer) =>
  layer.trim().split(/\s+(?![^(]*\))/).filter((t) => /^-?(\d*\.?\d+px|0)$/.test(t)).map((t) => parseFloat(t));

const firstFamily = (v) => v.split(",")[0].trim().replace(/^["']|["']$/g, "").toLowerCase();

const RULES = Object.freeze([
  { id: "gradient", prompt: "decorative gradient?",
    test: (_, b) => /\b(?:repeating-)?(?:linear|radial|conic)-gradient\(/i.test(b) },
  { id: "large-radius", prompt: "radius ≥ 20px (pill or floating shell)?",
    test: (_, b) => decl(b, "border(?:-[a-z]+)*-radius").some((v) => px(v).some((n) => n >= 20)) },
  { id: "heavy-shadow", prompt: "shadow blur ≥ 24px?",
    test: (_, b) => decl(b, "box-shadow").some((v) => layers(v).some((l) => (lengths(l)[2] ?? 0) >= 24)) },
  { id: "hover-transform", prompt: "movement on hover?",
    test: (s, b) => /:hover/.test(s) && decl(b, "transform").some((v) => v !== "none") },
  { id: "glass", prompt: "glassmorphism?",
    test: (_, b) => decl(b, "(?:-webkit-)?backdrop-filter").some((v) => /blur\(/.test(v)) },
  { id: "eyebrow", prompt: "uppercase + letter-spacing label?",
    test: (_, b) => decl(b, "text-transform").includes("uppercase") && decl(b, "letter-spacing").length > 0 },
  { id: "before-dot", prompt: "status dot drawn with ::before?",
    test: (s, b) => /::?before/.test(s) && decl(b, "border-radius").some((v) => /^50%/.test(v)) },
  { id: "font-stack", prompt: "generic Arial/Segoe/Trebuchet stack?",
    test: (_, b) => decl(b, "font-family").some((v) => ["arial", "segoe ui", "trebuchet ms"].includes(firstFamily(v))) },
]);

// Comments become blank space of equal shape, so line numbers survive.
const uncomment = (css) => css.replace(/\/\*[\s\S]*?\*\//g, (c) => c.replace(/[^\n]/g, " "));

/** @returns {{id: string, prompt: string, line: number, selector: string}[]} */
export const cssSmells = (css) => {
  const src = uncomment(css);
  return [...src.matchAll(/([^{}]+)\{([^{}]*)\}/g)].flatMap((m) => {
    const selector = m[1].trim();
    const at = m.index + m[1].search(/\S/);
    const line = src.slice(0, at).split("\n").length;
    return RULES.filter((r) => r.test(selector, m[2]))
      .map(({ id, prompt }) => ({ id, prompt, line, selector }));
  });
};
