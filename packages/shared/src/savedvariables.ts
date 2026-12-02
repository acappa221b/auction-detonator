/**
 * Reader for World of Warcraft SavedVariables files (the files the game writes for an addon on
 * /reload, character change and logout).
 *
 * The file is Lua, but only a tiny subset of it: global assignments of literal values
 * (`NAME = { ["key"] = 1, [2] = "text", true, }`). This reader parses that subset as DATA.
 * It never runs Lua: a function call, an operator or any other code is a parse error.
 *
 * Lua tables become:
 *   - a JS array when the keys are exactly 1..n (in any order, no holes, no other keys);
 *   - otherwise a plain object; number keys become their string form ("2589").
 */

export type LuaValue = null | boolean | number | string | LuaValue[] | LuaTable;
export interface LuaTable {
  [key: string]: LuaValue;
}

export class SavedVariablesParseError extends Error {
  readonly line: number;
  readonly column: number;
  constructor(message: string, line: number, column: number) {
    super(`${message} (line ${line}, column ${column})`);
    this.name = "SavedVariablesParseError";
    this.line = line;
    this.column = column;
  }
}

export interface ParseOptions {
  /** Deepest table nesting accepted (a guard against broken or hostile files). */
  maxDepth?: number;
  /** Largest file accepted, in characters. */
  maxLength?: number;
}

const DEFAULTS: Required<ParseOptions> = { maxDepth: 200, maxLength: 256 * 1024 * 1024 };

const NUMBER = /-?(?:0[xX][0-9a-fA-F]+|(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?)/y;
const NAME = /[A-Za-z_][A-Za-z0-9_]*/y;

class Reader {
  private pos = 0;
  private readonly text: string;
  private readonly maxDepth: number;

  constructor(text: string, maxDepth: number) {
    this.text = text;
    this.maxDepth = maxDepth;
  }

  private where(at = this.pos): { line: number; column: number } {
    let line = 1;
    let last = -1;
    for (let i = 0; i < at; i++) {
      if (this.text.charCodeAt(i) === 10) {
        line++;
        last = i;
      }
    }
    return { line, column: at - last };
  }

  fail(message: string, at = this.pos): never {
    const { line, column } = this.where(at);
    throw new SavedVariablesParseError(message, line, column);
  }

  /** Skips spaces, newlines and comments (`-- [1]` and `--[[ ]]`). */
  skip(): void {
    const text = this.text;
    for (;;) {
      const c = text.charCodeAt(this.pos);
      if (c === 32 || c === 9 || c === 10 || c === 13 || c === 0xfeff) {
        this.pos++;
      } else if (c === 45 && text.charCodeAt(this.pos + 1) === 45) {
        this.pos += 2;
        const level = this.longBracketLevel();
        if (level >= 0) {
          this.readLongBracket(level);
        } else {
          while (this.pos < text.length && text.charCodeAt(this.pos) !== 10) {
            this.pos++;
          }
        }
      } else {
        return;
      }
    }
  }

  atEnd(): boolean {
    this.skip();
    return this.pos >= this.text.length;
  }

  private peek(): string {
    return this.text[this.pos] ?? "";
  }

  private expect(char: string): void {
    this.skip();
    if (this.text[this.pos] !== char) {
      this.fail(`expected "${char}"`);
    }
    this.pos++;
  }

  name(): string {
    this.skip();
    NAME.lastIndex = this.pos;
    const match = NAME.exec(this.text);
    if (!match) {
      this.fail("expected a name");
    }
    this.pos = NAME.lastIndex;
    return match[0];
  }

  /** `NAME = value` */
  assignment(): [string, LuaValue] {
    const name = this.name();
    this.expect("=");
    return [name, this.value(0)];
  }

  value(depth: number): LuaValue {
    this.skip();
    const c = this.peek();
    if (c === "{") {
      return this.table(depth + 1);
    }
    if (c === '"' || c === "'") {
      return this.quoted();
    }
    if (c === "[") {
      const level = this.longBracketLevel();
      if (level >= 0) {
        return this.readLongBracket(level);
      }
    }
    if (c === "-" || c === "." || (c >= "0" && c <= "9")) {
      return this.number();
    }
    const start = this.pos;
    const word = this.name();
    if (word === "true") return true;
    if (word === "false") return false;
    if (word === "nil") return null;
    return this.fail(`unexpected "${word}": only literal values are read, never code`, start);
  }

  private number(): number {
    NUMBER.lastIndex = this.pos;
    const match = NUMBER.exec(this.text);
    if (!match) {
      this.fail("bad number");
    }
    this.pos = NUMBER.lastIndex;
    const raw = match[0];
    const negative = raw.startsWith("-");
    const body = negative ? raw.slice(1) : raw;
    const value = /^0[xX]/.test(body) ? parseInt(body.slice(2), 16) : Number(body);
    if (Number.isNaN(value)) {
      this.fail(`bad number "${raw}"`);
    }
    return negative ? -value : value;
  }

  private quoted(): string {
    const text = this.text;
    const quote = text[this.pos];
    this.pos++;
    let out = "";
    let chunk = this.pos;
    for (;;) {
      if (this.pos >= text.length) {
        this.fail("unfinished string", chunk);
      }
      const c = text[this.pos];
      if (c === quote) {
        out += text.slice(chunk, this.pos);
        this.pos++;
        return out;
      }
      if (c === "\n") {
        this.fail("unfinished string");
      }
      if (c !== "\\") {
        this.pos++;
        continue;
      }
      out += text.slice(chunk, this.pos);
      this.pos++;
      const e = text[this.pos];
      const simple: Record<string, string> = { n: "\n", t: "\t", r: "\r", a: "\x07", b: "\b", f: "\f", v: "\v",
        "\\": "\\", '"': '"', "'": "'", "\n": "\n" };
      if (e !== undefined && simple[e] !== undefined) {
        out += simple[e];
        this.pos++;
        if (e === "\n" && text[this.pos] === "\r") this.pos++;
      } else if (e === "\r") {
        out += "\n";
        this.pos++;
        if (text[this.pos] === "\n") this.pos++;
      } else if (e !== undefined && e >= "0" && e <= "9") {
        let digits = "";
        while (digits.length < 3 && text[this.pos] >= "0" && text[this.pos] <= "9") {
          digits += text[this.pos];
          this.pos++;
        }
        const code = Number(digits);
        if (code > 255) {
          this.fail("bad escape");
        }
        out += String.fromCharCode(code);
      } else if (e === "x") {
        const hex = text.slice(this.pos + 1, this.pos + 3);
        if (!/^[0-9a-fA-F]{2}$/.test(hex)) {
          this.fail("bad escape");
        }
        out += String.fromCharCode(parseInt(hex, 16));
        this.pos += 3;
      } else {
        this.fail("bad escape");
      }
      chunk = this.pos;
    }
  }

  /** At "[" (or "[==["): the level of a long bracket, or -1 when it is not one. */
  private longBracketLevel(): number {
    const text = this.text;
    if (text[this.pos] !== "[") return -1;
    let i = this.pos + 1;
    let level = 0;
    while (text[i] === "=") {
      level++;
      i++;
    }
    return text[i] === "[" ? level : -1;
  }

  private readLongBracket(level: number): string {
    const text = this.text;
    const open = this.pos;
    this.pos += level + 2;
    if (text[this.pos] === "\r") this.pos++;
    if (text[this.pos] === "\n") this.pos++;
    const close = "]" + "=".repeat(level) + "]";
    const end = text.indexOf(close, this.pos);
    if (end < 0) {
      this.fail("unfinished long string", open);
    }
    const value = text.slice(this.pos, end);
    this.pos = end + close.length;
    return value;
  }

  private table(depth: number): LuaValue {
    if (depth > this.maxDepth) {
      this.fail("tables nested too deep");
    }
    this.expect("{");
    const entries: Array<[string | number, LuaValue]> = [];
    let next = 1;
    for (;;) {
      this.skip();
      if (this.peek() === "}") {
        this.pos++;
        break;
      }
      let key: string | number;
      if (this.peek() === "[" && this.longBracketLevel() < 0) {
        this.pos++;
        const k = this.value(depth);
        if (typeof k !== "string" && typeof k !== "number") {
          this.fail("a table key must be a string or a number");
        }
        key = k;
        this.expect("]");
        this.expect("=");
      } else {
        // `name = value` or a positional value.
        const save = this.pos;
        NAME.lastIndex = this.pos;
        const match = NAME.exec(this.text);
        let named = false;
        if (match && !["true", "false", "nil"].includes(match[0])) {
          this.pos = NAME.lastIndex;
          this.skip();
          if (this.peek() === "=" && this.text[this.pos + 1] !== "=") {
            this.pos++;
            key = match[0];
            named = true;
          }
        }
        if (!named) {
          this.pos = save;
          key = next++;
        }
      }
      const value = this.value(depth);
      if (value !== null) {
        entries.push([key!, value]);
      }
      this.skip();
      const sep = this.peek();
      if (sep === "," || sep === ";") {
        this.pos++;
      } else if (sep !== "}") {
        this.fail('expected "," or "}"');
      }
    }
    return toJs(entries);
  }
}

function toJs(entries: Array<[string | number, LuaValue]>): LuaValue {
  if (entries.length > 0 && entries.every(([k]) => typeof k === "number" && Number.isInteger(k) && k >= 1)) {
    const seen = new Set<number>();
    let max = 0; // a loop: Math.max(...seen) throws RangeError on very big tables
    for (const [k] of entries) {
      seen.add(k as number);
      if ((k as number) > max) max = k as number;
    }
    if (seen.size === entries.length && max === entries.length) {
      const list: LuaValue[] = new Array(entries.length);
      for (const [k, v] of entries) list[(k as number) - 1] = v;
      return list;
    }
  }
  const table: LuaTable = {};
  for (const [k, v] of entries) {
    setOwn(table, String(k), v);
  }
  return table;
}

/**
 * Sets a key as plain data. A plain `obj[key] = v` with the key "__proto__" would change the
 * object's prototype instead of adding a key; defineProperty always adds an own key.
 */
function setOwn(target: Record<string, LuaValue>, key: string, value: LuaValue): void {
  if (key === "__proto__") {
    Object.defineProperty(target, key, { value, writable: true, enumerable: true, configurable: true });
  } else {
    target[key] = value;
  }
}

/**
 * Parses a SavedVariables file: every global it assigns. `NAME = nil` is left out.
 * Throws SavedVariablesParseError on anything that is not literal data.
 */
export function parseSavedVariables(text: string, options: ParseOptions = {}): Record<string, LuaValue> {
  const opts = { ...DEFAULTS, ...options };
  if (text.length > opts.maxLength) {
    throw new SavedVariablesParseError(`file too large (${text.length} characters)`, 1, 1);
  }
  const reader = new Reader(text, opts.maxDepth);
  const globals: Record<string, LuaValue> = {};
  while (!reader.atEnd()) {
    const [name, value] = reader.assignment();
    if (value !== null) {
      setOwn(globals, name, value);
    }
  }
  return globals;
}

/** A table as an object (an array becomes {"1": ..., "2": ...}), or undefined. */
export function asTable(value: LuaValue | undefined): LuaTable | undefined {
  if (Array.isArray(value)) {
    const table: LuaTable = {};
    value.forEach((v, i) => {
      table[String(i + 1)] = v;
    });
    return table;
  }
  return value !== null && typeof value === "object" ? value : undefined;
}

/** A table as a list (an object with keys 1..n in order), or an empty list. */
export function asList(value: LuaValue | undefined): LuaValue[] {
  if (Array.isArray(value)) return value;
  const table = asTable(value);
  if (!table) return [];
  const out: LuaValue[] = [];
  for (let i = 1; table[String(i)] !== undefined; i++) out.push(table[String(i)]);
  return out;
}
