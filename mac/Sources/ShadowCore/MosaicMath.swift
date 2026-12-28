import Foundation
import CoreGraphics

/// 视频画面等比适配与马赛克遮罩条几何计算（纯逻辑，供播放器布局与单测共用）
public enum MosaicMath {
    public static func clampFraction(_ f: Double) -> Double {
        min(0.45, max(0.05, f))
    }

    /// 在容器内按比例 letterbox / pillarbox 居中放置视频，返回视频实际显示矩形（原点左上）
    public static func aspectFitRect(containerW: Double, containerH: Double, ratio: Double) -> CGRect {
        guard containerW > 0, containerH > 0, ratio > 0, ratio.isFinite else {
            return CGRect(x: 0, y: 0, width: max(0, containerW), height: max(0, containerH))
        }
        var w = containerW
        var h = w / ratio
        if h > containerH {
            h = containerH
            w = h * ratio
        }
        return CGRect(x: (containerW - w) / 2.0, y: (containerH - h) / 2.0, width: w, height: h)
    }

    /// 底部马赛克条在容器坐标系中的矩形（高度 = 视频显示高度 * fraction，底边贴合视频画面底边而非黑边）
    public static func mosaicStripRect(containerW: Double, containerH: Double, ratio: Double, fraction: Double) -> CGRect {
        let v = aspectFitRect(containerW: containerW, containerH: containerH, ratio: ratio)
        let sh = max(4.0, v.height * clampFraction(fraction))
        return CGRect(x: v.minX, y: v.maxY - sh, width: v.width, height: sh)
    }
}
