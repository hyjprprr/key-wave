package keywave

import std.sync.*

/* AppState：全局可变状态——配置、退出标志、托盘窗口句柄。
   UI 线程（菜单）和效果线程（每帧读配置）都会访问，因此所有 cfg 读写都过 mu；
   外部禁止直接碰 cfg 字段，一律用 snapshot() 取副本，避免持锁期间做耗时操作。 */
class AppState {
    let mu: Mutex = Mutex()
    var cfg: Config = Config()
    var stopped: Bool = false
    var hwnd: CPointer<Unit> = CPointer<Unit>()

    /* loadSettings：从磁盘读配置并整体替换内存中的 cfg。只在启动时调用一次，不做增量合并。 */
    func loadSettings(): Unit {
        let c = loadConfig()
        synchronized(mu) {
            cfg = c
        }
    }

    /* snapshot：复制一份配置快照交给调用方。
       返回副本而非引用，调用方拿着它跑一整帧、或建一整张菜单都不用持锁，
       也不会读到"改了一半的配置"（比如 ripple 已更新、tail 还是旧值）。 */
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

    /* saveCurrent：把当前配置落盘。每个 setXxx 改完都会调它，
       所以写盘频率等于用户点菜单的次数，这个量级可以接受。 */
    func saveCurrent(): Unit {
        saveConfig(snapshot())
    }

    /* setRipple：开关波纹效果，改完立即持久化（效果线程下一帧就能读到）。 */
    func setRipple(v: Bool): Unit {
        synchronized(mu) {
            cfg.rippleEnabled = v
        }
        saveCurrent()
    }

    /* setTail：开关光标尾巴。关掉时效果线程会顺带清空已采样的尾巴点。 */
    func setTail(v: Bool): Unit {
        synchronized(mu) {
            cfg.tailEnabled = v
        }
        saveCurrent()
    }

    /* setStrength：设置波纹强度档位（0 轻 / 1 中 / 2 强），范围校验在 loadConfig 里做。 */
    func setStrength(v: Int32): Unit {
        synchronized(mu) {
            cfg.strength = v
        }
        saveCurrent()
    }

    /* setFreqScale：设置脉冲频率倍率（0.5x ~ 2x），越界值在 loadConfig 里夹紧。 */
    func setFreqScale(v: Float64): Unit {
        synchronized(mu) {
            cfg.freqScale = v
        }
        saveCurrent()
    }

    /* setTailCm：设置尾巴长度（厘米），效果线程会按当前 DPI 换算成像素弧长。 */
    func setTailCm(v: Float64): Unit {
        synchronized(mu) {
            cfg.tailCm = v
        }
        saveCurrent()
    }

    /* setAutostart：记录自启状态。真正的注册表写入由 kw_autostart_set 完成，
       只有那边返回成功，调用方才把新状态同步到这里。 */
    func setAutostart(v: Bool): Unit {
        synchronized(mu) {
            cfg.autostart = v
        }
        saveCurrent()
    }

    /* requestStop：通知效果线程退出——只置标志位，不阻塞等待，避免退出时卡住 UI。 */
    func requestStop(): Unit {
        synchronized(mu) {
            stopped = true
        }
    }

    /* isStopped：效果线程每帧轮询的退出条件，必须在锁内读取。 */
    func isStopped(): Bool {
        var v = false
        synchronized(mu) {
            v = stopped
        }
        return v
    }
}
