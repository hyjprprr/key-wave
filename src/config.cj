package keywave

import std.env.*
import std.fs.*

/* Config：持久化配置。
   strength 是档位（0 轻 / 1 中 / 2 强）而不是幅值，freqScale 是频率倍率，
   tailCm 用厘米而非像素——用户能理解长度，像素数只跟屏幕有关。
   autostart 只作缓存展示，真值永远以注册表为准（见 loadConfig）。 */
class Config {
    var rippleEnabled: Bool = true
    var tailEnabled: Bool = true
    var strength: Int32 = 1
    var freqScale: Float64 = 1.0
    var tailCm: Float64 = 10.0
    var autostart: Bool = false
}

/* configDir：配置目录 %APPDATA%\KeyWave。
   取不到 APPDATA 就退回当前目录——宁可配置写到奇怪的地方，
   也不要因为一个环境变量缺失就让整个启动流程崩掉。 */
func configDir(): String {
    var base = "."
    if (let Some(v) <- getVariable("APPDATA")) {
        base = v
    }
    return base + "\\KeyWave"
}

/* configPath：配置文件的完整路径（目录 + config.json）。 */
func configPath(): String {
    return configDir() + "\\config.json"
}

/* memFind：朴素子串查找，返回首次出现的字节下标，找不到返回 -1。
   配置文件只有几百字节，O(n*m) 完全够用，
   不值得为它引依赖或手写 KMP——可读性比这点常数重要。 */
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

/* valueStart：定位 "key": 之后第一个非空白字节的下标，找不到返回 -1。
   这是手写取值的入口——只求能读回自己写出去的那几个字段，
   所以不做完整 JSON 解析：字符串转义、嵌套对象、数组一概不支持。
   找冒号时跳过空格，是为了容忍用户手改配置时留下的排版差异。 */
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

/* parseBoolField：取布尔字段，只认字面量 true / false。
   逐字节比较而不是先切字符串，是为了避免为几个字符分配临时 String；
   其它任何内容（缺字段、写成 1/0、被截断）一律返回默认值。 */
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

/* parseNumberField：取数值字段，手工扫可选负号 + 整数部分 + 可选小数部分。
   只认 0-9 与一个小数点，恰好覆盖本程序写出去的所有数值；
   不支持科学计数法——那不是本文件会写出来的格式。
   连一位数字都没读到（got=false）就返回默认值，避免把 "null" 之类当成 0。 */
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

/* loadConfig：读配置并做一次范围校验，任何异常都退回默认值。
   校验不是多余的：配置文件是用户可手改的，越界的 strength/freqScale
   会让波纹要么糊屏要么彻底看不见，还很难联想到是配置的问题。
   autostart 特意不从文件读，而以注册表真实状态为准——
   否则"配置说已开、注册表已被清理"会让菜单勾选骗人。 */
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
    c.autostart = kw_autostart_get() == 1
    return c
}

/* saveConfig：把配置序列化成一行 JSON 写盘（字段与顺序固定，便于人手看）。
   写失败只吞异常，不阻断运行——配置存不下也不该影响正在跑的效果；
   但注意这意味着"设置可能没持久化"，所以菜单操作不能依赖"写完就一定有"。 */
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
