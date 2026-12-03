import Foundation
import SQLite3

struct Dictation: Identifiable, Hashable {
    let id: Int64
    let date: Date
    let text: String
    let seconds: Double
    let latency: Double
    let app: String?
    let audio: String?
}

/// SQLite history plus WAV recordings in ~/Library/Application Support/Galah.
/// Everything stays on this Mac.
final class Store: ObservableObject {
    @Published private(set) var revision = 0
    let audioDir: URL
    private var db: OpaquePointer?
    private let queue = DispatchQueue(label: "store")
    private let TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(directory: URL = Config.dir) {
        audioDir = directory.appendingPathComponent("audio", isDirectory: true)
        try? FileManager.default.createDirectory(at: audioDir, withIntermediateDirectories: true)
        sqlite3_open(directory.appendingPathComponent("history.db").path, &db)
        // `command` is unused but kept so databases from earlier builds still open.
        exec("""
        CREATE TABLE IF NOT EXISTS dictations (
          id INTEGER PRIMARY KEY AUTOINCREMENT, ts REAL NOT NULL, text TEXT NOT NULL,
          raw_text TEXT NOT NULL, seconds REAL NOT NULL, latency REAL NOT NULL,
          app TEXT, audio TEXT, command TEXT);
        CREATE INDEX IF NOT EXISTS dictations_ts ON dictations(ts);
        """)
    }

    private func exec(_ sql: String) { sqlite3_exec(db, sql, nil, nil, nil) }

    func add(text: String, raw: String, samples: [Float], latency: Double, app: String?, saveAudio: Bool) {
        queue.async { [self] in
            var stmt: OpaquePointer?
            sqlite3_prepare_v2(db, "INSERT INTO dictations (ts,text,raw_text,seconds,latency,app) VALUES (?,?,?,?,?,?)", -1, &stmt, nil)
            sqlite3_bind_double(stmt, 1, Date().timeIntervalSince1970)
            sqlite3_bind_text(stmt, 2, text, -1, TRANSIENT)
            sqlite3_bind_text(stmt, 3, raw, -1, TRANSIENT)
            sqlite3_bind_double(stmt, 4, Double(samples.count) / Recorder.sampleRate)
            sqlite3_bind_double(stmt, 5, latency)
            if let app { sqlite3_bind_text(stmt, 6, app, -1, TRANSIENT) } else { sqlite3_bind_null(stmt, 6) }
            sqlite3_step(stmt)
            sqlite3_finalize(stmt)
            let id = sqlite3_last_insert_rowid(db)
            let name = "\(id).wav"
            if saveAudio, (try? Recorder.wav(samples).write(to: audioDir.appendingPathComponent(name))) != nil {
                exec("UPDATE dictations SET audio = '\(name)' WHERE id = \(id)")
            }
            DispatchQueue.main.async { self.revision += 1 }
        }
    }

    func list(limit: Int = 1000) -> [Dictation] {
        queue.sync {
            var stmt: OpaquePointer?
            sqlite3_prepare_v2(db, "SELECT id,ts,text,seconds,latency,app,audio FROM dictations ORDER BY ts DESC LIMIT ?", -1, &stmt, nil)
            sqlite3_bind_int(stmt, 1, Int32(limit))
            var rows: [Dictation] = []
            func str(_ i: Int32) -> String? {
                sqlite3_column_type(stmt, i) == SQLITE_NULL ? nil : String(cString: sqlite3_column_text(stmt, i))
            }
            while sqlite3_step(stmt) == SQLITE_ROW {
                rows.append(Dictation(
                    id: sqlite3_column_int64(stmt, 0),
                    date: Date(timeIntervalSince1970: sqlite3_column_double(stmt, 1)),
                    text: str(2) ?? "", seconds: sqlite3_column_double(stmt, 3),
                    latency: sqlite3_column_double(stmt, 4), app: str(5), audio: str(6)
                ))
            }
            sqlite3_finalize(stmt)
            return rows
        }
    }

    func find(_ id: Int64) -> Dictation? { list().first { $0.id == id } }

    func delete(_ d: Dictation) {
        queue.async { [self] in
            exec("DELETE FROM dictations WHERE id = \(d.id)")
            if let a = d.audio { try? FileManager.default.removeItem(at: audioDir.appendingPathComponent(a)) }
            DispatchQueue.main.async { self.revision += 1 }
        }
    }

    func deleteAll() {
        queue.async { [self] in
            exec("DELETE FROM dictations")
            try? FileManager.default.removeItem(at: audioDir)
            try? FileManager.default.createDirectory(at: audioDir, withIntermediateDirectories: true)
            DispatchQueue.main.async { self.revision += 1 }
        }
    }
}
