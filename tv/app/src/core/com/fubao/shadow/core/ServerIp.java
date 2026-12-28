package com.fubao.shadow.core;

/**
 * 服务地址屏幕键盘输入与 IPv4 校验（纯 Java，无 Android 依赖）。
 * 遥控器只有方向键与 OK 时，用户在屏幕数字键盘上输入带小数点的 IPv4（端口默认 8765），
 * 不再依赖实体数字键盲输一长串数字。
 */
public final class ServerIp {
    public static final int DEFAULT_PORT = 8765;
    public static final String EXAMPLE_IP = "152.136.109.23";
    public static final int MAX_LEN = 15;

    private ServerIp() { }

    /** 处理屏幕键盘按键：data 为 0-9 / "." / "back" / "clear" / "example"。 */
    public static String onKey(String cur, String data) {
        String s = cur == null ? "" : cur;
        if (data == null) return s;
        if ("back".equals(data)) return s.length() == 0 ? "" : s.substring(0, s.length() - 1);
        if ("clear".equals(data)) return "";
        if ("example".equals(data)) return EXAMPLE_IP;
        if (s.length() >= MAX_LEN) return s;
        if (data.length() == 1 && Character.isDigit(data.charAt(0))) {
            // 拒绝单段首位的多余前导零（如 01），用户可按退格修改
            String lastSeg = s;
            int dot = s.lastIndexOf('.');
            if (dot >= 0) lastSeg = s.substring(dot + 1);
            if ("0".equals(lastSeg) && data.charAt(0) == '0') return s;
            return s + data;
        }
        if (".".equals(data)) {
            if (s.isEmpty() || s.endsWith(".")) return s;
            int dots = 0;
            for (int i = 0; i < s.length(); i++) if (s.charAt(i) == '.') dots++;
            if (dots >= 3) return s;
            String lastSeg = s.substring(s.lastIndexOf('.') + 1);
            if (lastSeg.isEmpty()) return s;
            return s + ".";
        }
        return s;
    }

    /** 严格 IPv4 校验：恰好 4 段，每段 1–3 位数字、无多余前导零、首段 1–255，其余 0–255。 */
    public static boolean validIpv4(String ip) {
        if (ip == null) return false;
        String[] parts = ip.split("\\.", -1);
        if (parts.length != 4) return false;
        for (int i = 0; i < 4; i++) {
            String p = parts[i];
            if (p.length() < 1 || p.length() > 3 || !p.matches("\\d+")) return false;
            if (p.length() > 1 && p.charAt(0) == '0') return false;
            int v = Integer.parseInt(p);
            if (i == 0 ? (v < 1 || v > 255) : (v < 0 || v > 255)) return false;
        }
        return true;
    }

    /** 生成完整服务地址；非法输入返回 null。兼容旧无点小数数字串与已带 http(s):// 的输入。 */
    public static String toBaseUrl(String raw) {
        String s = raw == null ? "" : raw.trim();
        if (s.isEmpty()) return null;
        while (s.endsWith("/")) s = s.substring(0, s.length() - 1);
        if (s.startsWith("http://") || s.startsWith("https://")) return s.isEmpty() ? null : s;
        if (validIpv4(s)) return "http://" + s + ":" + DEFAULT_PORT;
        // 兼容实体数字键直接输入的无点数字串
        String ip = parseDigitsToIpv4(s);
        return ip == null ? null : "http://" + ip + ":" + DEFAULT_PORT;
    }

    /** 输入不合法时的简短中文提示。 */
    public static String errorMessage(String raw) {
        String s = raw == null ? "" : raw.trim();
        if (s.isEmpty()) return "请输入服务器 IPv4 地址（例如 192.168.1.50）";
        if (s.indexOf('.') >= 0 || s.length() > 12) {
            return "IP 格式不正确：需为 4 段数字（如 192.168.1.50），首段 1–255、其余 0–255";
        }
        return "数字串无法对应唯一 IP，建议补小数点输入（如 192.168.1.50）";
    }

    /** 旧版无点小数解析（保留兼容实体数字键输入），规则与历史实现一致。 */
    public static String parseDigitsToIpv4(String digits) {
        if (digits == null || digits.length() < 4 || digits.length() > 12 || !digits.matches("\\d+")) return null;
        String best = null;
        int n = digits.length();
        for (int a = 1; a <= 3 && a < n - 2; a++) {
            for (int b = 1; b <= 3 && a + b < n - 1; b++) {
                for (int c = 1; c <= 3 && a + b + c < n; c++) {
                    int d = n - a - b - c;
                    if (d < 1 || d > 3) continue;
                    String s1 = digits.substring(0, a), s2 = digits.substring(a, a + b);
                    String s3 = digits.substring(a + b, a + b + c), s4 = digits.substring(a + b + c);
                    if ((s1.length() > 1 && s1.charAt(0) == '0') || (s2.length() > 1 && s2.charAt(0) == '0')
                            || (s3.length() > 1 && s3.charAt(0) == '0') || (s4.length() > 1 && s4.charAt(0) == '0')) continue;
                    int v1 = Integer.parseInt(s1), v2 = Integer.parseInt(s2);
                    int v3 = Integer.parseInt(s3), v4 = Integer.parseInt(s4);
                    if (v1 < 1 || v1 > 255 || v2 > 255 || v3 > 255 || v4 > 255) continue;
                    String ip = v1 + "." + v2 + "." + v3 + "." + v4;
                    if (best == null) best = ip;
                    else if (a == 3 && b == 3 && c == 3) best = ip;
                }
            }
        }
        return best;
    }

    /** 从当前服务地址提取纯 IPv4（用于进入手动键盘时的预填，方便只改最后一段）。 */
    public static String prefillFromBase(String base) {
        if (base == null) return "";
        String s = base.replace("http://", "").replace("https://", "");
        int slash = s.indexOf('/');
        if (slash >= 0) s = s.substring(0, slash);
        int colon = s.indexOf(':');
        if (colon >= 0) s = s.substring(0, colon);
        return validIpv4(s) ? s : "";
    }
}
