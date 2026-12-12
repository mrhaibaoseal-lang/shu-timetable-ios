import CoreGraphics
import Foundation
import ImageIO

// 黑白介面的中央應有大片彩色底圖。空白、純文字或只有紅色定位點都不算通過。
let url = URL(fileURLWithPath: CommandLine.arguments[1])
guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
    let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
else { fatalError("無法開啟模擬器截圖") }
let w = 160
let h = 320
var pixels = [UInt8](repeating: 0, count: w * h * 4)
pixels.withUnsafeMutableBytes { buffer in
    let context = CGContext(
        data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
        space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
    )!
    context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
}
var colored = 0
for y in 80..<200 {
    for x in 10..<150 {
        let i = (y * w + x) * 4
        let r = Int(pixels[i]), g = Int(pixels[i + 1]), b = Int(pixels[i + 2])
        if max(r, g, b) - min(r, g, b) > 24 { colored += 1 }
    }
}
print("校園圖區域彩色取樣 \(colored) / 16800")
guard colored > 1500 else { fatalError("校園底圖未正常顯示，請檢查截圖") }
