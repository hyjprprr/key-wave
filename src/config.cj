package keywave

import std.env.*
import std.fs.*

class Config {
    var rippleEnabled: Bool = true
    var tailEnabled: Bool = true
    var strength: Int32 = 1
    var freqScale: Float64 = 1.0
    var tailCm: Float64 = 10.0
    var autostart: Bool = false
}

func configDir(): String {
    var base = "."
    if (let Some(v) <- getVariable("APPDATA")) {
        base = v
    }
    return base + "\\KeyWave"
}

func configPath(): String {
    return configDir() + "\\config.json"
}

func memFind(src: Array<UInt8>, pat: Array<UInt8>): Int64 {
    if (pat.size == 0 || src.size < pat.size) {
        return -1
    }
    var i = 0
    let last = src.size - pat.size
    while (i <= last) {
        var j = 0
        var ok = true
        while (j < pat.size) {
            if (src[i + j] != pat[j]) {
                ok = false
                break
            }
            j += 1
        }
        if (ok) {
            return i
        }
        i += 1
    }
    return -1
}

func valueStart(bytes: Array<UInt8>, key: String): Int64 {
    let pat = ("\"" + key + "\"").toArray()
    let k = memFind(bytes, pat)
    if (k < 0) {
        return -1
    }
    var i = k + pat.size
    while (i < bytes.size && bytes[i] != UInt8(58)) {
        i += 1
    }
    if (i >= bytes.size) {
        return -1
    }
    i += 1
    while (i < bytes.size) {
        let c = bytes[i]
        if (c == UInt8(32) || c == UInt8(9) || c == UInt8(10) || c == UInt8(13)) {
            i += 1
        } else {
            break
        }
    }
    return i
}

func parseBoolField(text: String, key: String, def: Bool): Bool {
    let bytes = text.toArray()
    var i = valueStart(bytes, key)
    if (i < 0) {
        return def
    }
    if (i + 4 <= bytes.size && bytes[i] == UInt8(116) && bytes[i + 1] == UInt8(114) &&
        bytes[i + 2] == UInt8(117) && bytes[i + 3] == UInt8(101)) {
        return true
    }
    if (i + 5 <= bytes.size && bytes[i] == UInt8(102) && bytes[i + 1] == UInt8(97) &&
        bytes[i + 2] == UInt8(108) && bytes[i + 3] == UInt8(115) && bytes[i + 4] == UInt8(101)) {
        return false
    }
    return def
}

func parseNumberField(text: String, key: String, def: Float64): Float64 {
    let bytes = text.toArray()
    var i = valueStart(bytes, key)
    if (i < 0) {
        return def
    }
    var neg = false
    if (i < bytes.size && bytes[i] == UInt8(45)) {
        neg = true
        i += 1
    }
    var got = false
    var val = 0.0
    while (i < bytes.size && bytes[i] >= UInt8(48) && bytes[i] <= UInt8(57)) {
        val = val * 10.0 + Float64(Int64(bytes[i]) - 48)
        i += 1
        got = true
    }
    if (i < bytes.size && bytes[i] == UInt8(46)) {
        i += 1
        var f = 0.1
        while (i < bytes.size && bytes[i] >= UInt8(48) && bytes[i] <= UInt8(57)) {
            val += Float64(Int64(bytes[i]) - 48) * f
            f *= 0.1
            i += 1
            got = true
        }
    }
    if (!got) {
        return def
    }
    if (neg) {
        return -val
    }
    return val
}

func loadConfig(): Config {
    let c = Config()
    try {
        Directory.create(configDir(), recursive: true)
    } catch (e: Exception) {
        /* 目录已存在或不可创建时继续，读取失败会回退默认值 */
    }
    try {
        let text = String.fromUtf8(File.readFrom(configPath()))
        c.rippleEnabled = parseBoolField(text, "rippleEnabled", true)
        c.tailEnabled = parseBoolField(text, "tailEnabled", true)
        c.strength = Int32(parseNumberField(text, "strength", 1.0))
        c.freqScale = parseNumberField(text, "freqScale", 1.0)
        c.tailCm = parseNumberField(text, "tailCm", 10.0)
    } catch (e: Exception) {
        /* 文件缺失或损坏：使用默认值 */
    }
    if (c.strength < 0) {
        c.strength = 0
    }
    if (c.strength > 2) {
        c.strength = 2
    }
    if (c.freqScale < 0.5) {
        c.freqScale = 0.5
    }
    if (c.freqScale > 2.0) {
        c.freqScale = 2.0
    }
    if (c.tailCm != 5.0 && c.tailCm != 15.0) {
        c.tailCm = 10.0
    }
    c.autostart = (unsafe { kw_autostart_get() }) == 1
    return c
}

func saveConfig(c: Config): Unit {
    let text = "{\"rippleEnabled\":${c.rippleEnabled},\"tailEnabled\":${c.tailEnabled}," +
        "\"strength\":${c.strength},\"freqScale\":${c.freqScale},\"tailCm\":${c.tailCm}}"
    try {
        Directory.create(configDir(), recursive: true)
    } catch (e: Exception) {
        /* 已存在 */
    }
    try {
        File.writeTo(configPath(), text.toArray())
    } catch (e: Exception) {
        /* 保存失败不阻断运行 */
    }
}
