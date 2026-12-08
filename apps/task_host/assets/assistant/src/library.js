// The browser half of the assistant's closed component library, built from
// the same priv/assistant/library.json the server's gate checks against
// (docs/architecture/2026-12-02-operations-assistant.md). No actions,
// functions, Query or Mutation are declared: the only effects are the two
// buttons, which ask the host page to act (see actions.js).
import { createLibrary, defineComponent } from "@openuidev/react-lang";
import { z } from "zod/v4";

const IDENTIFIER = /^[A-Za-z0-9][A-Za-z0-9_.-]{0,127}$/;

/** A prop's zod schema; `refs` maps component names to defined components. */
export function schema(type, refs) {
  if (type === "string") return z.string();
  if (type === "identifier") return z.string().regex(IDENTIFIER);
  if (type.optional) return schema(type.optional, refs).optional();
  if (type.enum) return z.enum(type.enum);
  if (type.list) {
    const items = type.list.map((name) => refs.get(name).ref);
    return z.array(items.length === 1 ? items[0] : z.union(items));
  }
  throw new Error(`unknown prop type ${JSON.stringify(type)}`);
}

const dependencies = (component) =>
  component.props.flatMap(({ type }) => (type.list ?? type.optional?.list ?? []));

/** Defines every component after the components it lists, then the library. */
export function buildLibrary(spec, renderers) {
  const refs = new Map();
  let pending = spec.components;
  while (pending.length) {
    const ready = pending.filter((c) => dependencies(c).every((d) => refs.has(d)));
    if (!ready.length) throw new Error("library components form a cycle");
    for (const c of ready) {
      const props = z.object(Object.fromEntries(c.props.map(({ name, type }) => [name, schema(type, refs)])));
      refs.set(c.name, defineComponent({ name: c.name, description: c.description, props, component: renderers[c.name] }));
    }
    pending = pending.filter((c) => !refs.has(c.name));
  }
  return createLibrary({ root: spec.root, components: spec.components.map((c) => refs.get(c.name)) });
}
