export type Field = {
  type: "text" | "flag" | "number" | "texts";
  description?: string;
  required?: true;
  oneOf?: readonly string[];
};

export type Shape = Record<string, Field>;

export type Input = Record<string, unknown>;

const SCHEMA_TYPES = {
  text: { type: "string" },
  flag: { type: "boolean" },
  number: { type: "integer" },
  texts: { type: "array", items: { type: "string" } },
} as const;

const PROBLEMS = {
  text: "must be text",
  flag: "must be true or false",
  number: "must be a whole number",
  texts: "must be a list of texts",
} as const;

function fits(field: Field, value: unknown): boolean {
  if (field.type === "text") return typeof value === "string";
  if (field.type === "flag") return typeof value === "boolean";
  if (field.type === "number") return Number.isInteger(value);
  return Array.isArray(value) && value.every((item) => typeof item === "string");
}

/** The JSON Schema a client reads to know what a tool takes. */
export function schemaOf(shape: Shape): object {
  const properties: Record<string, object> = {};
  for (const [name, field] of Object.entries(shape)) {
    properties[name] = {
      ...SCHEMA_TYPES[field.type],
      ...(field.oneOf ? { enum: field.oneOf } : {}),
      ...(field.description ? { description: field.description } : {}),
    };
  }
  const required = Object.keys(shape).filter((name) => shape[name].required);
  return { type: "object", properties, ...(required.length ? { required } : {}), additionalProperties: false };
}

/** Refuses what a tool was not made to take, saying which field and why. */
export function checkInput(tool: string, shape: Shape, input: Input): void {
  for (const name of Object.keys(input)) {
    if (!shape[name]) throw new Error(`${name} is not a field of ${tool}.`);
  }
  for (const [name, field] of Object.entries(shape)) {
    const value = input[name];
    if (value === undefined || value === null) {
      if (field.required) throw new Error(`${name} is required.`);
      continue;
    }
    if (!fits(field, value)) throw new Error(`${name} ${PROBLEMS[field.type]}.`);
    if (field.oneOf && !field.oneOf.includes(value as string)) {
      throw new Error(`${name} must be one of: ${field.oneOf.join(", ")}.`);
    }
  }
}
