import { useEffect, useState } from "react";
import { onNavigate, onToast, send, useData } from "./bridge";
import { BrandMark, Icon } from "./components/Icon";
import { Models } from "./views/Models";
import { Settings } from "./views/Settings";
import { Transcriptions } from "./views/Transcriptions";

const tabs = [
  { id: "transcriptions", label: "Transcriptions", icon: "list" },
  { id: "models", label: "Models", icon: "layers" },
  { id: "settings", label: "Settings", icon: "settings" },
] as const;
type Tab = (typeof tabs)[number]["id"];

export function App() {
  const [tab, setTab] = useState<Tab>("transcriptions");
  const [toast, setToast] = useState<string | null>(null);
  const status = useData((d) => d.state.status);
  const ready = useData((d) => d.state.ready);
  const count = useData((d) => d.dictations.length);
  const downloading = useData((d) => d.state.models.some((m) => m.progress != null));

  useEffect(() => onNavigate((t) => { if (tabs.some((x) => x.id === t)) setTab(t as Tab); }), []);
  useEffect(() => onToast((msg) => {
    setToast(msg);
    const t = setTimeout(() => setToast(null), 3500);
    return () => clearTimeout(t);
  }), []);

  return (
    <div className="shell">
      <nav className="nav">
        <div className="brand">
          <span className="brand-mark"><BrandMark /></span>
          <span className="brand-name">Galah</span>
        </div>
        {tabs.map((t) => (
          <button key={t.id} className={`nav-item ${tab === t.id ? "active" : ""}`} onClick={() => setTab(t.id)}>
            <Icon name={t.icon} size={16} />
            {t.label}
            {t.id === "transcriptions" && count > 0 && <span className="count">{count}</span>}
            {t.id === "models" && downloading && <span className="spinner" style={{ marginLeft: "auto" }} />}
          </button>
        ))}
        <div className="nav-foot">
          <span className={`dot ${ready ? "" : "warn"}`} />
          <span>{status}</span>
        </div>
      </nav>
      <main className="main">
        {tab === "transcriptions" && <Transcriptions />}
        {tab === "models" && <Models />}
        {tab === "settings" && <Settings />}
      </main>
      {toast && <div className="toast" onClick={() => setToast(null)}>{toast}</div>}
    </div>
  );
}


