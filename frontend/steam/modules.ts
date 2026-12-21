// Access to Steam's own modules, found by what they contain, never by a module number.

interface WebpackRequire {
    (id: string): unknown;
    m: Record<string, unknown>;
}

type Chunks = Array<[string[], Record<string, unknown>, ((r: WebpackRequire) => void)?]>;

let cached: WebpackRequire | undefined;

/** Steam's module loader, taken by pushing a chunk that asks for it; asked again until Steam has it. */
function steamRequire(): WebpackRequire | undefined {
    if (cached) return cached;
    try {
        const chunks = Reflect.get(globalThis, "webpackChunksteamui") as Chunks | undefined;
        if (!Array.isArray(chunks)) return undefined;
        const key = `__jm_probe_${Date.now()}`;
        let captured: WebpackRequire | undefined;
        chunks.push([[key], { [key]: (_m: unknown, _e: unknown, r: WebpackRequire) => (captured = r) }, (r) => void r(((r as unknown as { s: string }).s = key))]);
        cached = captured;
    } catch {
        cached = undefined;
    }
    return cached;
}

// An ES module namespace object.
type ScriptFile = Record<string, unknown>;

// Chunks we imported ourselves, keyed by URL.
const fetched = new Map<string, ScriptFile>();
const asked = new Set<string>();

/** Vite builds of Steam have no webpack loader, so re-import the chunks the page already loaded (the browser hands back the cached module, nothing runs twice). */
function fetchFiles(): void {
    try {
        const urls = new Set<string>();
        document.querySelectorAll<HTMLLinkElement>('link[rel="modulepreload"]').forEach((el) => urls.add(el.href));
        document.querySelectorAll<HTMLScriptElement>('script[type="module"][src]').forEach((el) => urls.add(el.src));
        for (const url of urls) {
            if (asked.has(url) || new URL(url).origin !== location.origin) continue;
            asked.add(url);
            void import(/* @vite-ignore */ url).then(
                (file: ScriptFile) => void fetched.set(url, file),
                () => undefined,
            );
        }
    } catch {
        /* keep whatever we already have */
    }
}

function scriptFiles(): unknown[] {
    fetchFiles();
    // Same registry @steambrew/client uses, read off the global so this file stays import-free.
    const held = (Reflect.get(globalThis, "MILLENNIUM_API") as { modules?: unknown } | undefined)?.modules;
    const out = new Set<unknown>(held instanceof Map ? held.values() : []);
    for (const file of fetched.values()) out.add(file);
    return [...out];
}

/** True once there is something to search. */
export function modulesReady(): boolean {
    return !!steamRequire() || scriptFiles().length > 0;
}

function* exportsOf(mod: unknown): Generator<unknown> {
    if (!mod || (typeof mod !== "object" && typeof mod !== "function")) return;
    let keys: string[];
    try {
        keys = Object.keys(mod as object);
    } catch {
        return;
    }
    for (const key of keys) {
        let value: unknown;
        try {
            value = (mod as Record<string, unknown>)[key];
        } catch {
            /* a getter that throws is not a match */
            continue;
        }
        yield value;
    }
}

/** Every export of every module; a module that throws while loading is skipped. */
export function* allExports(filter?: (source: string) => boolean): Generator<unknown> {
    const req = steamRequire();
    if (!req) {
        // No per-module source text on ESM builds, so the filter can't apply here.
        for (const file of scriptFiles()) yield* exportsOf(file);
        return;
    }
    for (const id of Object.keys(req.m)) {
        let mod: unknown;
        try {
            if (filter && !filter(String(req.m[id]))) continue;
            mod = req(id);
        } catch {
            continue;
        }
        yield* exportsOf(mod);
    }
}

const found = new Map<string, unknown>();

/** Every export that passes `test`. */
export function resolveAll<T>(test: (value: unknown) => boolean, filter?: (source: string) => boolean): T[] {
    const hits: T[] = [];
    for (const value of allExports(filter)) {
        try {
            if (test(value) && !hits.includes(value as T)) hits.push(value as T);
        } catch {
            /* a test that throws is not a match */
        }
    }
    return hits;
}

/** The first export that passes `test`; a find is remembered, a miss is looked for again next time. */
export function resolveOnce<T>(label: string, test: (value: unknown) => boolean, filter?: (source: string) => boolean): T | undefined {
    if (found.has(label)) return found.get(label) as T;
    for (const value of allExports(filter)) {
        try {
            if (!test(value)) continue;
        } catch {
            continue;
        }
        found.set(label, value);
        return value as T;
    }
    return undefined;
}
