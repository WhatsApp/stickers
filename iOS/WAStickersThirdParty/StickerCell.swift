//
// Copyright (c) Meta Platforms, Inc. and affiliates.
// All rights reserved.
//
// This source code is licensed under the BSD-style license found in the
// LICENSE file in the root directory of this source tree.
//

import UIKit

final class StickerCell: UICollectionViewCell {

    private let imageView: UIImageView
    private let soundBadgeView: UIImageView

    private static let soundBadgeSize: CGFloat = 20

    var sticker: Sticker? {
        willSet {
            if newValue !== sticker {
                imageView.image = nil
            }
        }
        didSet {
            soundBadgeView.isHidden = sticker?.soundData == nil
            if oldValue !== sticker {
                if let currentSticker = sticker {
                    StickerPackManager.queue.async {
                        let image = currentSticker.imageData.image(withSize: CGSize(width: 256, height: 256))
                        DispatchQueue.main.async {
                            if let sticker = self.sticker, currentSticker === sticker {
                                self.imageView.image = image
                            }
                        }
                    }
                }
            }
        }
    }

    required override init(frame: CGRect) {
        imageView = UIImageView()
        imageView.contentMode = .scaleAspectFit
        soundBadgeView = UIImageView(image: StickerCell.soundBadgeImage)
        soundBadgeView.contentMode = .scaleAspectFit
        soundBadgeView.isHidden = true
        super.init(frame: frame)
        contentView.addSubview(imageView)
        contentView.addSubview(soundBadgeView)
    }

    required init?(coder aDecoder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        imageView.frame = contentView.bounds
        // Top left, scaled with the cell so the badge doesn't cover small stickers.
        let badgeSize = min(StickerCell.soundBadgeSize, max(12, (contentView.bounds.width * 0.3).rounded()))
        soundBadgeView.frame = CGRect(x: 0, y: 0, width: badgeSize, height: badgeSize)
    }

    /// A waveform badge that marks a sticker with a sound.
    private static let soundBadgeImage: UIImage = {
        let size = CGSize(width: soundBadgeSize, height: soundBadgeSize)
        UIGraphicsBeginImageContextWithOptions(size, false, 0)
        defer { UIGraphicsEndImageContext() }

        UIColor.black.withAlphaComponent(0.6).setFill()
        UIBezierPath(ovalIn: CGRect(origin: .zero, size: size)).fill()

        UIColor.white.setFill()
        let barWidth: CGFloat = 1.6
        let barSpacing: CGFloat = 1.4
        let barHeights: [CGFloat] = [4, 8, 11, 8, 4]
        let totalWidth = CGFloat(barHeights.count) * barWidth + CGFloat(barHeights.count - 1) * barSpacing
        var x = (size.width - totalWidth) / 2
        for height in barHeights {
            let bar = CGRect(x: x, y: (size.height - height) / 2, width: barWidth, height: height)
            UIBezierPath(roundedRect: bar, cornerRadius: barWidth / 2).fill()
            x += barWidth + barSpacing
        }
        return UIGraphicsGetImageFromCurrentImageContext() ?? UIImage()
    }()

}
