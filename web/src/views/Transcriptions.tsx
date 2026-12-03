import { useMemo, useState } from "react";
import { send, useData } from "../bridge";
import { Icon } from "../components/Icon";
import { dayLabel, time } from "../util";

export function Transcriptions() {
  const items = useData((d) => d.dictations);
  const [q, setQ] = useState("");
  const [copied, setCopied] = useState<number | null>(null);
  const [confirmAll, setConfirmAll] = useState(false);

  const filtered = useMemo(() => {
    const n = q.trim().toLowerCase();
    return n ? items.filter((d) => d.text.toLowerCase().includes(n) || (d.app ?? "").toLowerCase().includes(n)) : items;
  }, [items, q]);

  const stats = useMemo(() => {
    const words = items.reduce((a, d) => a + d.text.split(/\s+/).filter(Boolean).length, 0);
    const mins = items.reduce((a, d) => a + d.seconds, 0) / 60;
    const today = items.filter((d) => dayLabel(d.ts) === "Today").length;
    return { n: items.length, words, mins, today };
  }, [items]);

  const groups: [string, typeof filtered][] = [];
  for (const d of filtered) {
    const label = dayLabel(d.ts);
    if (groups.length && groups[groups.length - 1][0] === label) groups[groups.length - 1][1].push(d);
    else groups.push([label, [d]]);
  }

  return (
    <>
      <header className="page-head">
        <span className="page-title">Transcriptions</span>
        <span className="page-sub">Everything you've dictated</span>
        <span className="spacer" />
        <button className="btn ghost" onClick={() => send("revealData")}><Icon name="folder" size={14} /> Show files</button>
        {items.length > 0 && (
          confirmAll
            ? <button className="btn danger-solid" onClick={() => { send("deleteAll"); setConfirmAll(false); }} onMouseLeave={() => setConfirmAll(false)}>
                <Icon name="trash" size={14} /> Delete {items.length} forever?
              </button>
            : <button className="btn ghost danger" onClick={() => setConfirmAll(true)}><Icon name="trash" size={14} /> Delete all</button>
        )}
      </header>
      <div className="scroll">
        <div className="content">
          <div className="stats">
            <div className="stat"><div className="v">{stats.n.toLocaleString()}</div><div className="k">Dictations</div></div>
            <div className="stat"><div className="v">{stats.words.toLocaleString()}</div><div className="k">Words</div></div>
            <div className="stat"><div className="v">{stats.mins.toFixed(1)}</div><div className="k">Minutes spoken</div></div>
            <div className="stat"><div className="v">{stats.today}</div><div className="k">Today</div></div>
          </div>
          <label className="search">
            <Icon name="search" size={15} />
            <input placeholder="Search transcriptions" value={q} onChange={(e) => setQ(e.target.value)} />
          </label>

          {filtered.length === 0 && (
            <div className="empty" style={{ minHeight: 260 }}>
              <div>
                <Icon name="wave" size={28} />
                <h3>{q ? "No matches" : "Nothing here yet"}</h3>
                <p>{q ? `Nothing matches “${q}”.` : <>Hold <kbd>fn</kbd> anywhere, speak, and let go.</>}</p>
              </div>
            </div>
          )}

          {groups.map(([label, rows]) => (
            <div key={label}>
              <div className="group-label">{label}</div>
              {rows.map((d) => (
                <div className="card" key={d.id}>
                  <div className="meta">
                    <span>{time(d.ts)}</span>
                    {d.app && <span className="chip">{d.app}</span>}
                    <span>{d.seconds.toFixed(1)}s</span>
                    <span className="actions">
                      {d.hasAudio && <button className="icon-btn" title="Play" onClick={() => send("playAudio", { kind: "dictation", id: d.id })}><Icon name="play" size={14} /></button>}
                      <button className="icon-btn" title="Copy" onClick={() => { send("copy", { text: d.text.trim() }); setCopied(d.id); setTimeout(() => setCopied(null), 1200); }}>
                        <Icon name={copied === d.id ? "check" : "copy"} size={14} />
                      </button>
                      <button className="icon-btn" title="Delete" onClick={() => send("deleteDictation", { id: d.id })}><Icon name="trash" size={14} /></button>
                    </span>
                  </div>
                  <div className="text selectable">{d.text.trim()}</div>
                </div>
              ))}
            </div>
          ))}
        </div>
      </div>
    </>
  );
}
