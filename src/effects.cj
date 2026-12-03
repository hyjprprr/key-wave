package keywave

import std.collection.*
import std.math.*

/* readCursor：轮询光标当前屏幕坐标，返回 (是否成功, x, y)。
   失败时回退 (false, 0, 0)，调用方据此提交空波源清屏。
   为什么不用全局 WH_MOUSE_LL 钩子：低级钩子回调运行在系统输入关键路径上，
   即使只做原子写入，进入仓颉运行时也可能抛出未捕获异常并触发
   STATUS_FATAL_USER_CALLBACK_EXCEPTION。渲染循环直接轮询 GetCursorPos 即可。 */
func readCursor(): (Bool, Int32, Int32) {
    var pt = WinPoint()
    if (unsafe { GetCursorPos(inout pt) } == 0) {
        return (false, 0, 0)
    }
    return (true, pt.x, pt.y)
}

/* Ring：一次波纹脉冲，记录圆心、创建时刻与当时的 DPI。
   born 用 GetTickCount64 的毫秒值，半径和幅值都由"年龄"算出，所以只需要这一个时间戳；
   dpi 记的是按下时的缩放，跨屏拖动时半径按各自 DPI 缩放，观感才一致。 */
class Ring {
    var x: Int32 = 0
    var y: Int32 = 0
    var born: Int64 = 0
    var dpi: Int32 = 96

    /* init：记下脉冲落点、生成时刻与所在屏的 DPI（这三项决定了它后面长多大、活多久）。 */
    init(x: Int32, y: Int32, born: Int64, dpi: Int32) {
        this.x = x
        this.y = y
        this.born = born
        this.dpi = dpi
    }
}

/* Wake：尾巴上的一个采样点。仅在光标真的位移时记录，
   渲染层把相邻点连成一段"涟漪带"，长度按 tailCm 换算的弧长截断。 */
class Wake {
    var x: Int32 = 0
    var y: Int32 = 0
    var born: Int64 = 0
    var dpi: Int32 = 96

    /* init：记下尾巴采样点的位置、时刻与 DPI，后续只按年龄和弧长决定去留。 */
    init(x: Int32, y: Int32, born: Int64, dpi: Int32) {
        this.x = x
        this.y = y
        this.born = born
        this.dpi = dpi
    }
}

/* styleFactor：按光标类型给出"手感"系数——不同指针配不同的波纹节奏。
   系数会直接参与脉冲周期计算（见 runEffects），所以它实际调的是频率而非幅值：
   文本/忙碌类光标取小值让脉冲更疏，调整类取大值更活跃；未知类型统一 1.0。
   具体的类型编号与标准光标 ID 的对应关系见 platform.cj 的 CursorCache。 */
func styleFactor(style: Int32): Float64 {
    if (style == 1) {
        return 0.6
    }
    if (style == 2) {
        return 1.6
    }
    if (style == 3) {
        return 2.2
    }
    if (style == 4) {
        return 0.8
    }
    if (style == 5) {
        return 0.6
    }
    if (style == 6) {
        return 0.5
    }
    return 1.0
}

/* strengthMul：把菜单三档强度（0 轻 / 1 中 / 2 强）换算成幅值倍数。
   两头都夹紧：配置文件被手改成越界值时，波纹既不会糊屏也不会彻底看不见。 */
func strengthMul(strength: Int32): Float64 {
    if (strength <= 0) {
        return 0.5
    }
    if (strength >= 2) {
        return 1.6
    }
    return 1.0
}

/* absInt：整数绝对值。移动判定只要曼哈顿距离（|dx|+|dy|），
   用整数比较比转成浮点算距离更直接，也省掉一次开方。 */
func absInt(v: Int32): Int32 {
    if (v < 0) {
        return -v
    }
    return v
}

/* safeDpi：查光标所在显示器的有效 DPI，查询失败回退 96。
   所有半径/环宽/尾巴长度都按 dpi/96 缩放，回退值保证即使查询失败也画得出合理大小。 */
func safeDpi(x: Int32, y: Int32): Int32 {
    let d = kw_dpi_at(x, y)
    if (d <= 0) {
        return 96
    }
    return d
}

/* submitEmpty：向渲染层提交 0 个波源，让覆盖层自己隐藏。
   光标不可见、取不到坐标时都用它清场——否则上一帧的波纹会冻在屏幕上不散。 */
func submitEmpty(buf: CPointer<KwSource>): Unit {
    unsafe { kw_submit(buf, 0, 1.0) }
}

/* runEffects：效果线程主体，约 60Hz 轮询光标、生成波源、提交给渲染层。
   每帧流程：算 dt（夹在 8ms~100ms，防休眠唤醒后单帧跳变）→ 取配置快照
        → 读光标坐标/DPI/可见性 → 按频率产脉冲 → 位移够大才采尾巴点
        → 按年龄老化裁剪 → 填 64 槽的 KwSource 缓冲 → kw_submit。
   三对 ArrayList 两两互换复用，避免每帧新建容器把 GC 堆越推越高（长期驻留进程最怕这个）。
   buf 是 64 个 KwSource 的裸内存，容量必须与渲染层 kMaxSources 一致。 */
func runEffects(app: AppState): Unit {
    let buf = unsafe { LibC.malloc<KwSource>(count: 64) }
    var rings = ArrayList<Ring>()
    var wakes = ArrayList<Wake>()
    /* 复用缓冲，避免每帧新建 ArrayList 造成 GC 堆持续增长。 */
    var ringsSwap = ArrayList<Ring>()
    var wakesSwap = ArrayList<Wake>()
    var wakesCap = ArrayList<Wake>()
    var hasLast = false
    var lastX: Int32 = 0
    var lastY: Int32 = 0
    var pulseAcc = 0.0
    var smoothed = 1.0
    var lastTick = Int64(unsafe { GetTickCount64() })

    while (!app.isStopped()) {
        let now = Int64(unsafe { GetTickCount64() })
        var dt = Float64(now - lastTick) / 1000.0
        if (dt <= 0.0) {
            dt = 0.008
        }
        if (dt > 0.1) {
            dt = 0.1
        }
        lastTick = now
        let cfg = app.snapshot()

        let (okPos, px, py) = readCursor()
        if (!okPos) {
            submitEmpty(buf)
            sleep(Duration.millisecond * 16)
            continue
        }
        let dpi = safeDpi(px, py)
        var ci = WinCursorInfo()
        ci.cbSize = UInt32(sizeOf<WinCursorInfo>())
        let showing = (unsafe { GetCursorInfo(inout ci) } != 0) && ((ci.flags & CURSOR_SHOWING) != 0)
        if (!showing) {
            rings.clear()
            wakes.clear()
            pulseAcc = 0.0
            hasLast = false
            submitEmpty(buf)
            sleep(Duration.millisecond * 16)
            continue
        }

        let style = kw_cursor_style()
        let target = styleFactor(style)
        smoothed += (target - smoothed) * (1.0 - exp(-dt / 0.3))
        if (smoothed < 0.2) {
            smoothed = 0.2
        }

        if (cfg.rippleEnabled) {
            pulseAcc += dt
            let period = 1.0 / (1.6 * smoothed * cfg.freqScale)
            var guard = 0
            while (pulseAcc >= period && guard < 8) {
                pulseAcc -= period
                rings.add(Ring(px, py, now, dpi))
                guard += 1
            }
        } else {
            pulseAcc = 0.0
        }

        var moved = false
        if (hasLast) {
            moved = (absInt(px - lastX) + absInt(py - lastY)) >= 2
        }
        if (cfg.tailEnabled && moved) {
            wakes.add(Wake(px, py, now, dpi))
        }
        lastX = px
        lastY = py
        hasLast = true

        ringsSwap.clear()
        for (r in rings) {
            if (Float64(now - r.born) <= 600.0) {
                ringsSwap.add(r)
            }
        }
        let oldRings = rings
        rings = ringsSwap
        ringsSwap = oldRings

        if (!cfg.tailEnabled) {
            wakes.clear()
        }
        wakesSwap.clear()
        for (w in wakes) {
            if (Float64(now - w.born) <= 1000.0) {
                wakesSwap.add(w)
            }
        }
        let oldWakes = wakes
        wakes = wakesSwap
        wakesSwap = oldWakes

        if (wakes.size > 0) {
            let maxLen = cfg.tailCm * Float64(dpi) / 2.54
            var keepFrom = wakes.size
            var acc = 0.0
            var prevX = px
            var prevY = py
            var i = wakes.size - 1
            while (i >= 0) {
                let w = wakes[i]
                let ddx = Float64(prevX - w.x)
                let ddy = Float64(prevY - w.y)
                acc += sqrt(ddx * ddx + ddy * ddy)
                if (acc > maxLen) {
                    break
                }
                keepFrom = i
                prevX = w.x
                prevY = w.y
                i -= 1
            }
            var start = keepFrom
            if (wakes.size - start > 24) {
                start = wakes.size - 24
            }
            wakesCap.clear()
            var j = start
            while (j < wakes.size) {
                wakesCap.add(wakes[j])
                j += 1
            }
            let oldCap = wakes
            wakes = wakesCap
            wakesCap = oldCap
        }

        let sm = strengthMul(cfg.strength)
        var idx = 0
        for (r in rings) {
            if (idx >= 64) {
                break
            }
            let age = Float64(now - r.born) / 1000.0
            let sc = Float64(r.dpi) / 96.0
            var s = KwSource()
            s.x = Float32(r.x)
            s.y = Float32(r.y)
            s.radius = Float32(age * 240.0 * sc)
            s.amplitude = Float32(0.9 * exp(-age / 0.45) * sm)
            s.bandWidth = Float32(20.0 * sc)
            s.kind = 0
            unsafe { buf.write(idx, s) }
            idx += 1
        }
        for (w in wakes) {
            if (idx >= 64) {
                break
            }
            let age = Float64(now - w.born) / 1000.0
            let sc = Float64(w.dpi) / 96.0
            var s = KwSource()
            s.x = Float32(w.x)
            s.y = Float32(w.y)
            s.radius = Float32(age * 90.0 * sc)
            s.amplitude = Float32(0.85 * exp(-age / 0.45) * sm)
            s.bandWidth = Float32(34.0 * sc)
            s.kind = 1
            unsafe { buf.write(idx, s) }
            idx += 1
        }

        unsafe { kw_submit(buf, Int32(idx), 1.0) }
        sleep(Duration.millisecond * 16)
    }

    unsafe { LibC.free(buf) }
}
