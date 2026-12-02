package keywave

import std.collection.*
import std.math.*

@C
func mouseHookProc(nCode: Int32, wParam: UIntNative, lParam: CPointer<Unit>): IntNative {
    if (nCode >= 0 && !lParam.isNull()) {
        let info = unsafe { CPointer<WinMsllHook>(lParam).read() }
        let t = unsafe { GetTickCount64() }
        unsafe { kw_note_mouse(info.pt.x, info.pt.y, t) }
    }
    return unsafe { CallNextHookEx(CPointer<Unit>(), nCode, wParam, lParam) }
}

func readCursor(now: Int64): (Bool, Int32, Int32) {
    var hx: Int32 = 0
    var hy: Int32 = 0
    var htick: UInt64 = 0
    unsafe { kw_hook_latest(inout hx, inout hy, inout htick) }
    if (htick > 0 && now - Int64(htick) <= 100) {
        return (true, hx, hy)
    }
    var pt = WinPoint()
    if (unsafe { GetCursorPos(inout pt) } == 0) {
        return (false, 0, 0)
    }
    return (true, pt.x, pt.y)
}

class Ring {
    var x: Int32 = 0
    var y: Int32 = 0
    var born: Int64 = 0
    var dpi: Int32 = 96

    init(x: Int32, y: Int32, born: Int64, dpi: Int32) {
        this.x = x
        this.y = y
        this.born = born
        this.dpi = dpi
    }
}

class Wake {
    var x: Int32 = 0
    var y: Int32 = 0
    var born: Int64 = 0
    var dpi: Int32 = 96

    init(x: Int32, y: Int32, born: Int64, dpi: Int32) {
        this.x = x
        this.y = y
        this.born = born
        this.dpi = dpi
    }
}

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

func strengthMul(strength: Int32): Float64 {
    if (strength <= 0) {
        return 0.5
    }
    if (strength >= 2) {
        return 1.6
    }
    return 1.0
}

func absInt(v: Int32): Int32 {
    if (v < 0) {
        return -v
    }
    return v
}

func safeDpi(x: Int32, y: Int32): Int32 {
    let d = kw_dpi_at(x, y)
    if (d <= 0) {
        return 96
    }
    return d
}

func submitEmpty(buf: CPointer<KwSource>): Unit {
    unsafe { kw_submit(buf, 0, 1.0) }
}

func runEffects(app: AppState): Unit {
    let buf = unsafe { LibC.malloc<KwSource>(count: 64) }
    var rings = ArrayList<Ring>()
    var wakes = ArrayList<Wake>()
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

        let (okPos, px, py) = readCursor(now)
        if (!okPos) {
            submitEmpty(buf)
            sleep(Duration.millisecond * 8)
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
            sleep(Duration.millisecond * 8)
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

        var keepR = ArrayList<Ring>()
        for (r in rings) {
            if (Float64(now - r.born) <= 600.0) {
                keepR.add(r)
            }
        }
        rings = keepR

        if (!cfg.tailEnabled) {
            wakes.clear()
        }
        var keepW = ArrayList<Wake>()
        for (w in wakes) {
            if (Float64(now - w.born) <= 1000.0) {
                keepW.add(w)
            }
        }
        wakes = keepW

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
            var capped = ArrayList<Wake>()
            var j = start
            while (j < wakes.size) {
                capped.add(wakes[j])
                j += 1
            }
            wakes = capped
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
        sleep(Duration.millisecond * 8)
    }

    unsafe { LibC.free(buf) }
}
