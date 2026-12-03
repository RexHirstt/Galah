export type Dictation = {
  id: number;
  ts: number; // seconds since 1970
  text: string;
  seconds: number;
  app?: string | null;
  hasAudio: boolean;
};

export type Model = {
  id: string;
  name: string;
  detail: string;
  languages: string;
  url: string;
  custom: boolean;
  active: boolean;
  downloaded: boolean;
  size: string | null;
  progress: number | null; // 0…1 while downloading
  error: string | null;
  unavailable: string | null; // e.g. "Needs macOS 15"
};

export type Settings = {
  model: string;
  hotkey: string;
  doubleTapToLock: boolean;
  restoreClipboard: boolean;
  sounds: boolean;
  saveAudio: boolean;
  trailingSpace: boolean;
};

export type AppState = {
  status: string;
  ready: boolean;
  permissions: { inputMonitoring: boolean; accessibility: boolean; mic: boolean };
  settings: Settings;
  models: Model[];
};
