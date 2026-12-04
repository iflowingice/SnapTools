import Cocoa

enum ScrollAppendResult {
    case initialFrame
    case stitched
    case unchanged
    case scrolledUp
    case lostTrack
}

/// 纵向滚动长截图智能拼接引擎（v3 完整版）
/// 特性：
/// 1. 自动识别真正发生滚动的“横向动区列”，彻底免疫固定左侧边栏/右侧栏干扰；
/// 2. 后续切片自动将左右固定不动侧边栏用背景色平滑留白，消除三栏网页（如 X/Twitter）左右重影；
/// 3. 拼接缝自动上移至远离窗口底端的安全区，消除底部悬浮广告条/二维码重影；
/// 4. 只裁剪保存每帧真正新增的像素切片，内存占用降低 80%+；
/// 5. 明确返回 unchanged / lostTrack 状态，滚太快时可实时提示用户回滑衔接。
final class ScrollStitcher {
    private struct PixelFrame {
        let width: Int
        let height: Int
        let bytesPerRow: Int
        let pixels: [UInt8] // RGBA8
    }

    private struct Slice {
        /// 已裁剪好的独立小条 CGImage（只保留实际用到的像素行，大幅节省内存）
        let image: CGImage
        let height: Int
    }

    private var baseWidth: Int = 0
    private var baseScale: CGFloat = 1.0
    private var colorSpace: CGColorSpace = CGColorSpaceCreateDeviceRGB()

    private var lastFrame: PixelFrame?
    private var slices: [Slice] = []
    private(set) var totalPixelHeight: Int = 0
    private(set) var stitchedFrameCount: Int = 0

    // 记录检测到的左右固定边栏宽度（像素），在后续切片中自动留白防重影
    private var detectedLeftStaticWidth: Int = 0
    private var detectedRightStaticWidth: Int = 0
    private var leftBgColor: (CGFloat, CGFloat, CGFloat) = (1, 1, 1)
    private var rightBgColor: (CGFloat, CGFloat, CGFloat) = (1, 1, 1)

    @discardableResult
    func appendFrame(_ cgImage: CGImage, backingScale: CGFloat) -> ScrollAppendResult {
        guard let current = extractPixels(from: cgImage) else { return .unchanged }

        // 第一帧作为基准
        guard let prev = lastFrame else {
            baseWidth = current.width
            baseScale = backingScale
            if let cs = cgImage.colorSpace {
                colorSpace = cs
            }
            slices = [Slice(image: cgImage, height: current.height)]
            totalPixelHeight = current.height
            stitchedFrameCount = 1
            lastFrame = current
            return .initialFrame
        }

        guard current.width == prev.width, current.height == prev.height else {
            return .unchanged
        }

        // 1. 找出真正发生滚动的横向动区采样 X 坐标
        let activeXs = detectActiveSampleXs(prev: prev, curr: current)
        guard activeXs.count >= 6 else {
            return .unchanged
        }

        // 检测并更新左右固定侧边栏边界（仅当侧边栏宽度 >= 90px 且连续静止时启用自动留白）
        updateStaticSidebarBounds(curr: current, activeXs: activeXs)

        // 2. 在动区列内精准定位顶部固定栏与底部固定栏
        let topFixed = detectTopFixedRows(prev: prev, curr: current, sampleXs: activeXs)
        let bottomFixed = detectBottomFixedRows(prev: prev, curr: current, topFixed: topFixed, sampleXs: activeXs)

        let activeStart = topFixed
        let activeEnd = current.height - bottomFixed
        let activeHeight = activeEnd - activeStart
        guard activeHeight >= 32 else { return .unchanged }

        // 3. 在动区内做双向位移搜索（同时检测向下滚动 shift > 0 与向上回滚 shift < 0）
        // 这样向上回滚时能精准识别为 .scrolledUp 并保持 lastFrame 在历史最深水位线，绝不产生重复拼接！
        guard let signedShift = findSignedShift(
            prev: prev,
            curr: current,
            activeStart: activeStart,
            activeEnd: activeEnd,
            sampleXs: activeXs
        ) else {
            return .lostTrack
        }

        if signedShift < 0 {
            return .scrolledUp
        }

        let shiftY = signedShift
        guard shiftY >= 4, shiftY < Int(Double(activeHeight) * 0.92) else {
            return .unchanged
        }

        // 4. 将拼接缝上移到远离底端的安全正文区，避免底部局部悬浮广告条/二维码重复
        let safeBottomMargin = min(
            max(bottomFixed, Int(Double(activeHeight) * 0.22)),
            max(0, activeHeight - shiftY - 24)
        )
        let trimFromPrev = max(bottomFixed, safeBottomMargin)

        var remainingTrim = trimFromPrev
        while remainingTrim > 0, let lastSlice = slices.popLast() {
            if lastSlice.height > remainingTrim {
                let keepH = lastSlice.height - remainingTrim
                if let cropped = lastSlice.image.cropping(to: CGRect(x: 0, y: 0, width: baseWidth, height: keepH)) {
                    slices.append(Slice(image: cropped, height: keepH))
                    totalPixelHeight -= remainingTrim
                } else {
                    totalPixelHeight -= lastSlice.height
                }
                remainingTrim = 0
            } else {
                totalPixelHeight -= lastSlice.height
                remainingTrim -= lastSlice.height
            }
        }

        let newContentStart = (current.height - trimFromPrev) - shiftY
        let newContentHeight = current.height - newContentStart
        guard newContentStart >= 0, newContentHeight > 0 else { return .unchanged }

        // 只裁剪保存本次新增的这一小条（大幅降低内存占用），并对左右固定边栏自动留白
        let cropRect = CGRect(x: 0, y: newContentStart, width: baseWidth, height: newContentHeight)
        guard let rawStrip = cgImage.cropping(to: cropRect) else { return .unchanged }
        let finalStrip = maskStaticSidebarsIfNeeded(strip: rawStrip)

        slices.append(Slice(image: finalStrip, height: newContentHeight))
        totalPixelHeight += newContentHeight
        stitchedFrameCount += 1
        lastFrame = current
        return .stitched
    }

    func buildFinalImage() -> (image: NSImage, pngData: Data?)? {
        guard baseWidth > 0, totalPixelHeight > 0, !slices.isEmpty else { return nil }

        let maxHeight = 28000
        let finalHeight = min(totalPixelHeight, maxHeight)

        guard let ctx = CGContext(
            data: nil,
            width: baseWidth,
            height: finalHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }

        ctx.interpolationQuality = .high

        var currentTopY = 0
        for slice in slices {
            if currentTopY >= finalHeight { break }
            let drawH = min(slice.height, finalHeight - currentTopY)
            guard drawH > 0 else { continue }

            let drawImg: CGImage?
            if drawH == slice.height {
                drawImg = slice.image
            } else {
                drawImg = slice.image.cropping(to: CGRect(x: 0, y: 0, width: baseWidth, height: drawH))
            }
            if let img = drawImg {
                let destY = finalHeight - currentTopY - drawH
                ctx.draw(img, in: CGRect(x: 0, y: destY, width: baseWidth, height: drawH))
            }
            currentTopY += drawH
        }

        guard let finalCG = ctx.makeImage() else { return nil }
        let logicalSize = NSSize(
            width: CGFloat(baseWidth) / max(baseScale, 1.0),
            height: CGFloat(finalHeight) / max(baseScale, 1.0)
        )
        let rep = NSBitmapImageRep(cgImage: finalCG)
        rep.size = logicalSize
        let nsImage = NSImage(size: logicalSize)
        nsImage.addRepresentation(rep)
        let pngData = rep.representation(using: .png, properties: [:])
        return (nsImage, pngData)
    }

    // MARK: - Static Sidebar Detection & Masking

    private func updateStaticSidebarBounds(curr: PixelFrame, activeXs: [Int]) {
        guard let firstActive = activeXs.first, let lastActive = activeXs.last else { return }
        let minSidebarPx = max(90, Int(Double(curr.width) * 0.12))
        let safeGap = 14

        // 左侧固定栏
        if firstActive - safeGap >= minSidebarPx {
            let candLeft = firstActive - safeGap
            if detectedLeftStaticWidth == 0 {
                detectedLeftStaticWidth = candLeft
                leftBgColor = sampleDominantBgColor(in: curr, x: max(4, min(16, candLeft / 4)))
            } else {
                detectedLeftStaticWidth = min(detectedLeftStaticWidth, candLeft)
            }
        } else {
            detectedLeftStaticWidth = 0
        }

        // 右侧固定栏
        let rightSpan = curr.width - lastActive - safeGap
        if rightSpan >= minSidebarPx {
            if detectedRightStaticWidth == 0 {
                detectedRightStaticWidth = rightSpan
                rightBgColor = sampleDominantBgColor(in: curr, x: min(curr.width - 5, curr.width - max(12, rightSpan / 4)))
            } else {
                detectedRightStaticWidth = min(detectedRightStaticWidth, rightSpan)
            }
        } else {
            detectedRightStaticWidth = 0
        }
    }

    private func sampleDominantBgColor(in frame: PixelFrame, x: Int) -> (CGFloat, CGFloat, CGFloat) {
        let clampedX = max(0, min(frame.width - 1, x))
        var rs: [UInt8] = [], gs: [UInt8] = [], bs: [UInt8] = []
        let step = max(1, frame.height / 24)
        var y = Int(Double(frame.height) * 0.15)
        let yEnd = Int(Double(frame.height) * 0.85)
        while y < yEnd {
            let idx = y * frame.bytesPerRow + clampedX * 4
            rs.append(frame.pixels[idx])
            gs.append(frame.pixels[idx + 1])
            bs.append(frame.pixels[idx + 2])
            y += step
        }
        guard !rs.isEmpty else { return (1, 1, 1) }
        rs.sort(); gs.sort(); bs.sort()
        let mid = rs.count / 2
        return (CGFloat(rs[mid]) / 255.0, CGFloat(gs[mid]) / 255.0, CGFloat(bs[mid]) / 255.0)
    }

    private func maskStaticSidebarsIfNeeded(strip: CGImage) -> CGImage {
        guard detectedLeftStaticWidth > 0 || detectedRightStaticWidth > 0 else { return strip }
        let w = strip.width
        let h = strip.height
        guard let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return strip
        }
        ctx.draw(strip, in: CGRect(x: 0, y: 0, width: w, height: h))
        if detectedLeftStaticWidth > 0 {
            ctx.setFillColor(red: leftBgColor.0, green: leftBgColor.1, blue: leftBgColor.2, alpha: 1.0)
            ctx.fill(CGRect(x: 0, y: 0, width: detectedLeftStaticWidth, height: h))
        }
        if detectedRightStaticWidth > 0 {
            ctx.setFillColor(red: rightBgColor.0, green: rightBgColor.1, blue: rightBgColor.2, alpha: 1.0)
            ctx.fill(CGRect(x: w - detectedRightStaticWidth, y: 0, width: detectedRightStaticWidth, height: h))
        }
        return ctx.makeImage() ?? strip
    }

    // MARK: - Pixel Extraction & Active Region Detection

    private func extractPixels(from cgImage: CGImage) -> PixelFrame? {
        let w = cgImage.width
        let h = cgImage.height
        guard w > 0, h > 0 else { return nil }
        let bpr = w * 4
        var buffer = [UInt8](repeating: 0, count: bpr * h)
        let rgb = CGColorSpaceCreateDeviceRGB()
        let ok = buffer.withUnsafeMutableBytes { ptr -> Bool in
            guard let base = ptr.baseAddress,
                  let ctx = CGContext(
                    data: base,
                    width: w,
                    height: h,
                    bitsPerComponent: 8,
                    bytesPerRow: bpr,
                    space: rgb,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return false }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        return PixelFrame(width: w, height: h, bytesPerRow: bpr, pixels: buffer)
    }

    private func detectActiveSampleXs(prev: PixelFrame, curr: PixelFrame) -> [Int] {
        let w = curr.width
        let h = curr.height
        let xStart = max(2, Int(Double(w) * 0.03))
        let xEnd = min(w - 3, Int(Double(w) * 0.96))
        guard xEnd > xStart else { return [] }

        let colCount = min(64, max(16, (xEnd - xStart) / 6))
        let yStart = Int(Double(h) * 0.12)
        let yEnd = Int(Double(h) * 0.88)
        let yStep = max(2, (yEnd - yStart) / 48)

        var activeXs: [Int] = []
        for i in 0..<colCount {
            let x = xStart + (xEnd - xStart) * i / max(1, colCount - 1)
            var changedSamples = 0
            var y = yStart
            while y < yEnd {
                let idxA = y * prev.bytesPerRow + x * 4
                let idxB = y * curr.bytesPerRow + x * 4
                let diff = abs(Int(prev.pixels[idxA]) - Int(curr.pixels[idxB]))
                    + abs(Int(prev.pixels[idxA + 1]) - Int(curr.pixels[idxB + 1]))
                    + abs(Int(prev.pixels[idxA + 2]) - Int(curr.pixels[idxB + 2]))
                if diff > 12 {
                    changedSamples += 1
                }
                y += yStep
            }
            if changedSamples >= 2 {
                activeXs.append(x)
            }
        }
        return activeXs
    }

    private func robustRowDifference(_ a: PixelFrame, rowA: Int, _ b: PixelFrame, rowB: Int, sampleXs: [Int]) -> Double {
        let offA = rowA * a.bytesPerRow
        let offB = rowB * b.bytesPerRow
        var diffs: [Int] = []
        diffs.reserveCapacity(sampleXs.count)

        for x in sampleXs {
            let iA = offA + x * 4
            let iB = offB + x * 4
            let d = abs(Int(a.pixels[iA]) - Int(b.pixels[iB]))
                + abs(Int(a.pixels[iA + 1]) - Int(b.pixels[iB + 1]))
                + abs(Int(a.pixels[iA + 2]) - Int(b.pixels[iB + 2]))
            diffs.append(d)
        }
        guard !diffs.isEmpty else { return 255.0 }
        diffs.sort()
        let keepCount = max(1, Int(Double(diffs.count) * 0.75))
        var sum = 0
        for i in 0..<keepCount {
            sum += diffs[i]
        }
        return Double(sum) / Double(keepCount * 3)
    }

    private func detectTopFixedRows(prev: PixelFrame, curr: PixelFrame, sampleXs: [Int]) -> Int {
        let maxCheck = Int(Double(curr.height) * 0.45)
        var fixed = 0
        while fixed < maxCheck {
            if robustRowDifference(prev, rowA: fixed, curr, rowB: fixed, sampleXs: sampleXs) < 2.5 {
                fixed += 1
            } else {
                break
            }
        }
        return fixed >= 10 ? fixed : 0
    }

    private func detectBottomFixedRows(prev: PixelFrame, curr: PixelFrame, topFixed: Int, sampleXs: [Int]) -> Int {
        let maxCheck = Int(Double(curr.height - topFixed) * 0.30)
        var fixed = 0
        while fixed < maxCheck {
            let row = curr.height - 1 - fixed
            if robustRowDifference(prev, rowA: row, curr, rowB: row, sampleXs: sampleXs) < 2.5 {
                fixed += 1
            } else {
                break
            }
        }
        return fixed >= 10 ? fixed : 0
    }

    /// 双向位移搜索：
    /// - 返回 > 0：用户向下滚动（页面内容上移，curr[y] ≈ prev[y + shift]）
    /// - 返回 < 0：用户向上回滚（页面内容下移，prev[y] ≈ curr[y + |shift|]）
    /// - 返回 nil：无法匹配（滚太快无重叠）
    private func findSignedShift(
        prev: PixelFrame,
        curr: PixelFrame,
        activeStart: Int,
        activeEnd: Int,
        sampleXs: [Int]
    ) -> Int? {
        let downMatch = findOneWayShift(
            source: prev,
            target: curr,
            activeStart: activeStart,
            activeEnd: activeEnd,
            sampleXs: sampleXs
        )
        let upMatch = findOneWayShift(
            source: curr,
            target: prev,
            activeStart: activeStart,
            activeEnd: activeEnd,
            sampleXs: sampleXs
        )

        switch (downMatch, upMatch) {
        case let (.some(d), .some(u)):
            // 双向都有候选时，谁的匹配误差更低就采信谁（彻底杜绝回滚撞上正向假匹配！）
            return (u.cost < d.cost) ? -u.shift : d.shift
        case let (.some(d), .none):
            return d.shift
        case let (.none, .some(u)):
            return -u.shift
        case (.none, .none):
            return nil
        }
    }

    /// 单向搜索：寻找 shift > 0 使得 target[y] ≈ source[y + shift]
    private func findOneWayShift(
        source: PixelFrame,
        target: PixelFrame,
        activeStart: Int,
        activeEnd: Int,
        sampleXs: [Int]
    ) -> (shift: Int, cost: Double)? {
        let activeHeight = activeEnd - activeStart
        let minShift = 4
        let stripHeight = min(48, max(20, activeHeight / 6))
        guard activeHeight > stripHeight + minShift + 4 else { return nil }

        let searchTemplateEnd = activeStart + max(0, min(activeHeight / 4, activeHeight - stripHeight - minShift))
        var bestTemplateY = activeStart
        var bestTexture: Double = -1
        var y = activeStart
        while y <= searchTemplateEnd {
            let score = stripTextureScore(target, startY: y, height: stripHeight, sampleXs: sampleXs)
            if score > bestTexture {
                bestTexture = score
                bestTemplateY = y
            }
            y += 4
        }

        let maxAllowedShift = min(Int(Double(activeHeight) * 0.88), activeEnd - stripHeight - bestTemplateY)
        guard maxAllowedShift >= minShift else { return nil }

        func matchCost(shift: Int) -> Double {
            let rowStep = max(1, stripHeight / 10)
            var sum = 0.0
            var count = 0
            var r = 0
            while r < stripHeight {
                sum += robustRowDifference(
                    source,
                    rowA: bestTemplateY + shift + r,
                    target,
                    rowB: bestTemplateY + r,
                    sampleXs: sampleXs
                )
                count += 1
                r += rowStep
            }
            return count > 0 ? sum / Double(count) : 255.0
        }

        var bestShift = -1
        var bestCost = 255.0
        var costSum = 0.0
        var costSamples = 0
        var s = minShift
        while s <= maxAllowedShift {
            let c = matchCost(shift: s)
            costSum += c
            costSamples += 1
            if c < bestCost {
                bestCost = c
                bestShift = s
            }
            s += 4
        }
        guard bestShift >= minShift else { return nil }

        let fineLow = max(minShift, bestShift - 5)
        let fineHigh = min(maxAllowedShift, bestShift + 5)
        for cand in fineLow...fineHigh {
            let c = matchCost(shift: cand)
            if c < bestCost {
                bestCost = c
                bestShift = cand
            }
        }

        guard bestCost < 16.0 else { return nil }

        let safeOverlapEnd = max(activeStart + bestShift + 24, activeEnd - Int(Double(activeHeight) * 0.15))
        let overlapHeight = safeOverlapEnd - (activeStart + bestShift)
        var finalCost = bestCost
        if overlapHeight >= 24 {
            let checkRows = 7
            var rowCosts: [Double] = []
            rowCosts.reserveCapacity(checkRows)
            for i in 0..<checkRows {
                let offset = (overlapHeight - 1) * i / max(1, checkRows - 1)
                let targetRow = activeStart + offset
                let sourceRow = targetRow + bestShift
                if sourceRow < source.height {
                    rowCosts.append(robustRowDifference(source, rowA: sourceRow, target, rowB: targetRow, sampleXs: sampleXs))
                }
            }
            if !rowCosts.isEmpty {
                rowCosts.sort()
                let medianCost = rowCosts[rowCosts.count / 2]
                guard medianCost < 16.0 else { return nil }
                finalCost = (bestCost + medianCost) * 0.5
            }
        }

        let meanCost = costSamples > 0 ? costSum / Double(costSamples) : 255.0
        if bestCost > 6.0 && meanCost < bestCost * 1.15 {
            return nil
        }

        return (bestShift, finalCost)
    }

    private func stripTextureScore(_ frame: PixelFrame, startY: Int, height: Int, sampleXs: [Int]) -> Double {
        let stepY = max(2, height / 8)
        var score = 0.0
        var y = startY
        while y < startY + height - stepY {
            let off = y * frame.bytesPerRow
            let offNext = (y + stepY) * frame.bytesPerRow
            for i in 0..<(sampleXs.count - 1) {
                let x = sampleXs[i]
                let xNext = sampleXs[i + 1]
                let idx = off + x * 4
                let idxR = off + xNext * 4
                let idxD = offNext + x * 4
                let dx = abs(Int(frame.pixels[idx]) - Int(frame.pixels[idxR]))
                    + abs(Int(frame.pixels[idx + 1]) - Int(frame.pixels[idxR + 1]))
                let dy = abs(Int(frame.pixels[idx]) - Int(frame.pixels[idxD]))
                    + abs(Int(frame.pixels[idx + 1]) - Int(frame.pixels[idxD + 1]))
                score += Double(dx + dy)
            }
            y += stepY
        }
        return score
    }
}
