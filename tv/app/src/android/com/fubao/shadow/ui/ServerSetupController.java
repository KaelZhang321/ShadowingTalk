package com.fubao.shadow.ui;

import android.content.Context;
import android.content.SharedPreferences;
import android.media.MediaPlayer;
import android.os.SystemClock;
import android.util.Log;
import com.fubao.shadow.audio.Recorder;
import com.fubao.shadow.audio.StreamPlayer;
import com.fubao.shadow.core.AiTemplates;
import com.fubao.shadow.core.Dates;
import com.fubao.shadow.core.Deck;
import com.fubao.shadow.core.Fmt;
import com.fubao.shadow.core.LoopConfig;
import com.fubao.shadow.core.Model;
import com.fubao.shadow.core.Plan;
import com.fubao.shadow.core.PracticeState;
import com.fubao.shadow.core.Progress;
import com.fubao.shadow.core.QuoteFinder;
import com.fubao.shadow.core.ReviewQueue;
import com.fubao.shadow.core.ShadowScore;
import com.fubao.shadow.core.Shelf;
import com.fubao.shadow.core.ServerIp;
import com.fubao.shadow.core.Steps;
import com.fubao.shadow.core.TvNav;
import com.fubao.shadow.core.VocabBook;
import com.fubao.shadow.core.VoiceCommands;
import com.fubao.shadow.core.WordResolver;
import com.fubao.shadow.data.OnlineApi;
import com.fubao.shadow.data.ThumbLoader;
import java.io.ByteArrayOutputStream;
import java.io.InputStream;
import java.util.ArrayList;
import java.util.Collections;
import java.util.Comparator;
import java.util.List;
import com.fubao.shadow.ui.Ui.HardItem;
import com.fubao.shadow.ui.Ui.Host;

/** ServerSetupController —— 服务地址浮层、云端切换、UDP 扫描与屏幕数字键盘 IP 校验。
 * 从原 Ui 上帝类拆出的独立协作类，通过包级门面引用（ui）读写共享会话状态。
 */
final class ServerSetupController {
    private final Ui ui;

    ServerSetupController(Ui ui) { this.ui = ui; }

    /** 打开服务地址配置浮层（设置页可见按钮「服务地址与连接」或遥控器设置键）。 */
    public void openServerSetup() {
        ui.closeAllModals();
        ui.serverSetupOpen = true; ui.serverSetupEditing = false; ui.serverSetupInput = ""; ui.serverSetupMsg = "";
        ui.foc = 0;
        ui.host.invalidate(); ui.traceState();
    }

    /** 校验并应用候选地址；save=false 表示恢复内置云端默认（清除手动保存）。 */
    void applyServerBase(final String cand, final boolean save) {
        ui.serverSetupMsg = "正在校验 " + cand + " …";
        ui.host.invalidate();
        ui.api.checkBaseAsync(cand, new OnlineApi.Cb<String>() {
            @Override public void ok(String v) {
                if (save) ui.api.setBase(v); else ui.api.clearBase();
                ui.serverSetupMsg = "已连接 " + v + "，正在重新加载目录…";
                ui.serverSetupEditing = false; ui.serverSetupOpen = false;
                ui.startCatalog();
            }
            @Override public void fail(String err) {
                ui.serverSetupMsg = err;
                ui.host.invalidate(); ui.traceState();
            }
        });
    }

    void scanLanBase() {
        ui.serverSetupMsg = "正在扫描局域网服务（UDP " + OnlineApi.DISCOVERY_PORT + "）…";
        ui.host.invalidate();
        ui.api.scanLanAsync(new OnlineApi.Cb<String>() {
            @Override public void ok(String v) {
                ui.serverSetupMsg = "已发现局域网服务 " + v; ui.serverSetupOpen = false;
                ui.startCatalog();
            }
            @Override public void fail(String err) {
                ui.serverSetupMsg = err; ui.host.invalidate(); ui.traceState();
            }
        });
    }

    /** 兼容无点数字串的解析（屏幕键盘默认带小数点输入，实体数字键可选补充）。 */
    static String parseIpv4Digits(String digits) {
        return ServerIp.parseDigitsToIpv4(digits);
    }

    void commitServerInput() {
        String raw = ui.serverSetupInput == null ? "" : ui.serverSetupInput.trim();
        String cand = ServerIp.toBaseUrl(raw);
        if (cand == null) {
            ui.serverSetupMsg = ServerIp.errorMessage(raw);
            ui.host.invalidate(); ui.traceState();
            return;
        }
        ui.applyServerBase(cand, true);
    }
}
