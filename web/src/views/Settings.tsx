import type { ReactNode } from "react";
import { send, useData } from "../bridge";
import type { Settings as S } from "../types";

function set<K extends keyof S>(key: K, value: S[K]) {
  send("setSetting", { key, value });
}

function Toggle({ on, onChange }: { on: boolean; onChange: (v: boolean) => void }) {
  return <button className={`toggle ${on ? "on" : ""}`} onClick={() => onChange(!on)} aria-pressed={on} />;
}

function Field({ label, hint, children }: { label: string; hint?: ReactNode; children: ReactNode }) {
  return (
    <div className="field">
      <div className="grow">
        <div className="lbl">{label}</div>
        {hint && <div className="hint">{hint}</div>}
      </div>
      {children}
    </div>
  );
}

export function Settings() {
  const s = useData((d) => d.state.settings);
  const perms = useData((d) => d.state.permissions);

  return (
    <>
      <header className="page-head"><span className="page-title">Settings</span></header>
      <div className="scroll">
        <div className="form">
          <div className="group-title">Dictation</div>
          <div className="group">
            <Field label="Hotkey" hint="Hold to dictate. Press Space while holding it to lock hands-free.">
              <select value={s.hotkey} onChange={(e) => set("hotkey", e.target.value)}>
                <option value="fn">fn / 🌐</option>
                <option value="right_option">Right ⌥ Option</option>
                <option value="left_option">Left ⌥ Option</option>
                <option value="right_command">Right ⌘ Command</option>
                <option value="right_control">Right ⌃ Control</option>
                <option value="right_shift">Right ⇧ Shift</option>
              </select>
            </Field>
            <Field label="Double-tap for hands-free"><Toggle on={s.doubleTapToLock} onChange={(v) => set("doubleTapToLock", v)} /></Field>
            <Field label="Add a space after each dictation"><Toggle on={s.trailingSpace} onChange={(v) => set("trailingSpace", v)} /></Field>
            <Field label="Put my clipboard back after pasting"><Toggle on={s.restoreClipboard} onChange={(v) => set("restoreClipboard", v)} /></Field>
            <Field label="Sounds"><Toggle on={s.sounds} onChange={(v) => set("sounds", v)} /></Field>
          </div>

          <div className="group-title">History</div>
          <div className="group">
            <Field label="Keep audio recordings" hint="Saved next to your history so you can replay them. Text is always kept.">
              <Toggle on={s.saveAudio} onChange={(v) => set("saveAudio", v)} />
            </Field>
            <Field label="Data folder" hint="History, recordings and settings. Nothing leaves this Mac.">
              <button className="btn" onClick={() => send("revealData")}>Show in Finder</button>
            </Field>
          </div>

          <div className="group-title">Permissions</div>
          <div className="group">
            {([["Microphone", perms.mic], ["Input Monitoring (detect the hotkey)", perms.inputMonitoring], ["Accessibility (paste into apps)", perms.accessibility]] as const).map(([name, ok]) => (
              <Field key={name} label={name}>
                <span className="perm"><span className={`dot ${ok ? "" : "warn"}`} />{ok ? "Allowed" : "Needed"}</span>
                {!ok && <button className="btn" onClick={() => send("openPrivacy")}>Open Settings</button>}
              </Field>
            ))}
          </div>
        </div>
      </div>
    </>
  );
}
