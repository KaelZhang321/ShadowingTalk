package com.fubao.shadow.core;

import org.junit.Test;
import static org.junit.Assert.*;

public class ServerIpTest {
    @Test
    public void keypadSequenceBuildsDottedIpv4() {
        String s = "";
        for (String k : new String[]{"1", "9", "2", ".", "1", "6", "8", ".", "3", "1", ".", "5", "0"}) {
            s = ServerIp.onKey(s, k);
        }
        assertEquals("192.168.31.50", s);
        assertTrue(ServerIp.validIpv4(s));
        assertEquals("http://192.168.31.50:8765", ServerIp.toBaseUrl(s));
    }

    @Test
    public void keypadGuardsDotsLengthAndBackspace() {
        String s = ServerIp.onKey("", ".");
        assertEquals("", s); // 不能以点开头
        s = "192.168.1.5";
        assertEquals(s, ServerIp.onKey(s, ".")); // 已有 3 个点不再加
        assertEquals("192.168.1.", ServerIp.onKey(s, "back"));
        assertEquals("192.168.1.25", ServerIp.onKey(ServerIp.onKey(s, "back"), "2") + "5");
        assertEquals("", ServerIp.onKey("1.2", "clear"));
        assertEquals(ServerIp.EXAMPLE_IP, ServerIp.onKey("9.9", "example"));
        String long15 = "123.123.123.123";
        assertEquals(long15, ServerIp.onKey(long15, "5"));
        // 前导零不重复追加 0
        assertEquals("0", ServerIp.onKey("0", "0"));
    }

    @Test
    public void ipv4ValidationBoundaries() {
        assertTrue(ServerIp.validIpv4("152.136.109.23"));
        assertTrue(ServerIp.validIpv4("1.0.0.1"));
        assertFalse(ServerIp.validIpv4("0.1.1.1"));
        assertFalse(ServerIp.validIpv4("256.1.1.1"));
        assertFalse(ServerIp.validIpv4("192.168.01.5"));
        assertFalse(ServerIp.validIpv4("192.168.1"));
        assertFalse(ServerIp.validIpv4("192..1.1"));
        assertFalse(ServerIp.validIpv4("a.b.c.d"));
        assertNull(ServerIp.toBaseUrl("192.168.1.999"));
        assertEquals("http://152.136.109.23:8765", ServerIp.toBaseUrl("152.136.109.23/"));
    }

    @Test
    public void legacyDigitsAndPrefill() {
        assertEquals("http://152.136.109.23:8765", ServerIp.toBaseUrl("15213610923"));
        assertEquals("152.136.109.23", ServerIp.prefillFromBase("http://152.136.109.23:8765"));
        assertEquals("192.168.1.6", ServerIp.prefillFromBase("http://192.168.1.6:8765/"));
        assertEquals("", ServerIp.prefillFromBase("http://my-host.local:8765"));
        assertNotNull(ServerIp.errorMessage(""));
    }
}
