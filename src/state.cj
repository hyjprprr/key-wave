package keywave

import std.sync.*

class AppState {
    let mu: Mutex = Mutex()
    var cfg: Config = Config()
    var stopped: Bool = false
    var hwnd: CPointer<Unit> = CPointer<Unit>()

    func loadSettings(): Unit {
        let c = loadConfig()
        synchronized(mu) {
            cfg = c
        }
    }

    func snapshot(): Config {
        var out = Config()
        synchronized(mu) {
            out.rippleEnabled = cfg.rippleEnabled
            out.tailEnabled = cfg.tailEnabled
            out.strength = cfg.strength
            out.freqScale = cfg.freqScale
            out.tailCm = cfg.tailCm
            out.autostart = cfg.autostart
        }
        return out
    }

    func saveCurrent(): Unit {
        saveConfig(snapshot())
    }

    func setRipple(v: Bool): Unit {
        synchronized(mu) {
            cfg.rippleEnabled = v
        }
        saveCurrent()
    }

    func setTail(v: Bool): Unit {
        synchronized(mu) {
            cfg.tailEnabled = v
        }
        saveCurrent()
    }

    func setStrength(v: Int32): Unit {
        synchronized(mu) {
            cfg.strength = v
        }
        saveCurrent()
    }

    func setFreqScale(v: Float64): Unit {
        synchronized(mu) {
            cfg.freqScale = v
        }
        saveCurrent()
    }

    func setTailCm(v: Float64): Unit {
        synchronized(mu) {
            cfg.tailCm = v
        }
        saveCurrent()
    }

    func setAutostart(v: Bool): Unit {
        synchronized(mu) {
            cfg.autostart = v
        }
        saveCurrent()
    }

    func requestStop(): Unit {
        synchronized(mu) {
            stopped = true
        }
    }

    func isStopped(): Bool {
        var v = false
        synchronized(mu) {
            v = stopped
        }
        return v
    }
}
