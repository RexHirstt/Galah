import { useSyncExternalStore } from "react";
import type { AppState, Dictation } from "./types";

/// Two-way bridge to the native app. Swift pushes JSON to window.__pf(msg);
/// the UI sends commands through the "pf" WKScriptMessageHandler.
/// In a normal browser (npm run dev) it falls back to sample data so the UI can be worked on.

type Data = { state: AppState; dictations: Dictation[] };

const native = (window as any).webkit?.messageHandlers?.pf;
export const isNative = !!native;

let data: Data = isNative ? emptyData() : sampleData();
const listeners = new Set<() => void>();
const navListeners = new Set<(tab: string) => void>();
const toastListeners = new Set<(msg: string) => void>();

function emit() {
  listeners.forEach((l) => l());
}

(window as any).__pf = (msg: { type: string; data: any }) => {
  switch (msg.type) {
    case "state": data = { ...data, state: msg.data }; break;
    case "dictations": data = { ...data, dictations: msg.data }; break;
    case "navigate": navListeners.forEach((l) => l(msg.data)); return;
    case "toast": toastListeners.forEach((l) => l(msg.data)); return;
    default: return;
  }
  emit();
};

export function send(cmd: string, args: Record<string, unknown> = {}) {
  if (native) native.postMessage({ cmd, ...args });
  else sampleCommand(cmd, args);
}

export function useData<T>(select: (d: Data) => T): T {
  return useSyncExternalStore(
    (cb) => { listeners.add(cb); return () => listeners.delete(cb); },
    () => select(data),
  );
}

export function onNavigate(fn: (tab: string) => void) {
  navListeners.add(fn);
  return () => { navListeners.delete(fn); };
}

export function onToast(fn: (msg: string) => void) {
  toastListeners.add(fn);
  return () => { toastListeners.delete(fn); };
}

if (isNative) send("ready");

// MARK: - Sample data for browser preview

function baseState(): AppState {
  return {
    status: "Ready",
    ready: true,
    permissions: { inputMonitoring: true, accessibility: true, mic: true },
    settings: {
      model: "v3", hotkey: "fn", doubleTapToLock: true, restoreClipboard: true, sounds: true,
      saveAudio: true, trailingSpace: true,
    },
    models: [],
  };
}

function emptyData(): Data {
  return { state: baseState(), dictations: [] };
}

function sampleData(): Data {
  const now = Date.now() / 1000;
  const s = baseState();
  const m = (id: string, name: string, detail: string, languages: string, extra: Partial<AppState["models"][number]> = {}) => ({
    id, name, detail, languages, url: "https://huggingface.co/FluidInference", custom: false, active: false,
    downloaded: false, size: null, progress: null, error: null, unavailable: null, ...extra,
  });
  s.models = [
    m("v3", "Parakeet TDT 0.6B v3", "The default. Fast and accurate.", "25 European languages", { active: true, downloaded: true, size: "461 MB" }),
    m("v2", "Parakeet TDT 0.6B v2", "Slightly more accurate on English.", "English", { progress: 0.42 }),
    m("tdtCtc110m", "Parakeet TDT-CTC 110M", "Small and quick. Good for older Macs.", "English"),
    m("bark3Clean", "Bark 3.0 Clean", "Drops “um”s, false starts and repeated words.", "English", { unavailable: "Needs macOS 15" }),
    m("hf:example/parakeet-custom", "example/parakeet-custom", "Parakeet v3 layout", "Custom", { custom: true, error: "example/parakeet-custom doesn’t look like a Parakeet Core ML model." }),
  ];
  return {
    state: s,
    dictations: [
      { id: 4, ts: now - 300, text: "Can we push the review to Thursday afternoon? I'd like one more day on the test plan.", seconds: 4.2, app: "Slack", hasAudio: true },
      { id: 3, ts: now - 4000, text: "The new onboarding flow cuts the steps from seven to four, and early tests show people finish it about twice as often.", seconds: 7.9, app: "Notes", hasAudio: true },
      { id: 2, ts: now - 90000, text: "Thanks for the intro! Happy to chat next week, Tuesday or Wednesday afternoon works best for me.", seconds: 5.1, app: "Mail", hasAudio: true },
    ],
  };
}

function sampleCommand(cmd: string, args: Record<string, unknown>) {
  console.log("[preview]", cmd, args);
  const st = data.state;
  if (cmd === "setSetting") data = { ...data, state: { ...st, settings: { ...st.settings, [args.key as string]: args.value } } };
  if (cmd === "modelUse") data = { ...data, state: { ...st, settings: { ...st.settings, model: args.model as string }, models: st.models.map((m) => ({ ...m, active: m.id === args.model })) } };
  if (cmd === "deleteDictation") data = { ...data, dictations: data.dictations.filter((d) => d.id !== args.id) };
  if (cmd === "deleteAll") data = { ...data, dictations: [] };
  emit();
}
