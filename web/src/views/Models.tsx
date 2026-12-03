import { useState } from "react";
import { send, useData } from "../bridge";
import { Icon } from "../components/Icon";
import type { Model } from "../types";

const families = [
  { id: "v3", label: "Parakeet v3 layout" },
  { id: "v2", label: "Parakeet v2 layout" },
  { id: "tdtCtc110m", label: "Parakeet 110M layout" },
  { id: "tdtJa", label: "Parakeet Japanese layout" },
];

function ModelRow({ m }: { m: Model }) {
  const downloading = m.progress != null;
  return (
    <div className={`model ${m.active ? "active" : ""}`}>
      <div className="grow">
        <div className="model-name">
          {m.name}
          {m.active && <span className="chip green">In use</span>}
          {m.unavailable && <span className="chip">{m.unavailable}</span>}
        </div>
        <div className="model-meta">
          <span>{m.languages}</span>
          <span>·</span>
          <span>{m.detail}</span>
          {m.size && <><span>·</span><span>{m.size}</span></>}
          <button className="link" onClick={() => send("openURL", { url: m.url })}>Hugging Face ↗</button>
        </div>
        {downloading && (
          <div className="progress"><div style={{ width: `${Math.round((m.progress ?? 0) * 100)}%` }} /></div>
        )}
        {m.error && <div className="model-error">{m.error}</div>}
      </div>
      <div className="model-actions">
        {downloading ? (
          <>
            <span className="pct">{Math.round((m.progress ?? 0) * 100)}%</span>
            <button className="btn" onClick={() => send("modelCancel", { model: m.id })}>Cancel</button>
          </>
        ) : m.active ? null : (
          <>
            {m.downloaded ? (
              <>
                <button className="icon-btn" title="Delete files" onClick={() => send("modelDelete", { model: m.id })}><Icon name="trash" size={14} /></button>
                <button className="btn primary" onClick={() => send("modelUse", { model: m.id })}>Use</button>
              </>
            ) : (
              <>
                {m.custom && <button className="icon-btn" title="Remove from list" onClick={() => send("modelRemove", { model: m.id })}><Icon name="trash" size={14} /></button>}
                <button className="btn" disabled={!!m.unavailable} onClick={() => send("modelDownload", { model: m.id })}>
                  <Icon name="download" size={14} /> Download
                </button>
              </>
            )}
          </>
        )}
      </div>
    </div>
  );
}

export function Models() {
  const models = useData((d) => d.state.models);
  const [ref, setRef] = useState("");
  const [family, setFamily] = useState("v3");
  const builtIn = models.filter((m) => !m.custom);
  const custom = models.filter((m) => m.custom);

  const add = () => {
    if (!ref.trim()) return;
    send("modelAdd", { ref: ref.trim(), family });
    setRef("");
  };

  return (
    <>
      <header className="page-head">
        <span className="page-title">Models</span>
        <span className="page-sub">Speech models run on this Mac. They're downloaded once from Hugging Face.</span>
      </header>
      <div className="scroll">
        <div className="form">
          <div className="group-title">Built in</div>
          <div className="group">{builtIn.map((m) => <ModelRow key={m.id} m={m} />)}</div>

          <div className="group-title">From Hugging Face</div>
          {custom.length > 0 && <div className="group">{custom.map((m) => <ModelRow key={m.id} m={m} />)}</div>}
          <div className="group add-model">
            <div className="field">
              <label className="search grow">
                <Icon name="search" size={15} />
                <input placeholder="owner/model or https://huggingface.co/owner/model/tree/main/folder"
                       value={ref} onChange={(e) => setRef(e.target.value)} onKeyDown={(e) => e.key === "Enter" && add()} />
              </label>
              <select value={family} onChange={(e) => setFamily(e.target.value)}>
                {families.map((f) => <option key={f.id} value={f.id}>{f.label}</option>)}
              </select>
              <button className="btn primary" disabled={!ref.trim()} onClick={add}>Add</button>
            </div>
            <div className="field hint-row">
              Any public repo with a Parakeet Core ML export works: <code>Preprocessor</code>, <code>Encoder</code>,{" "}
              <code>Decoder</code> and <code>JointDecision</code> (<code>.mlmodelc</code> or <code>.mlpackage</code>) plus{" "}
              <code>parakeet_vocab.json</code>. Pick the layout it was exported with.
            </div>
          </div>
        </div>
      </div>
    </>
  );
}
