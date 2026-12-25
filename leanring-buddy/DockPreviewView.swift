//
//  DockPreviewView.swift
//  leanring-buddy
//
//  The row (or, beside a side Dock, column) of window pictures, and where it goes.
//

import AppKit
import SwiftUI

/// Which screen edge the Dock is on.
enum DockEdge: Equatable {
    case bottom, left, right
}

/// Sizes are worked out here rather than by SwiftUI, as the window needs them first.
struct DockPreviewLayout {
    let edge: DockEdge
    let thumbnailSize: CGSize
    let panelSize: CGSize

    static let largestThumbnailSize = CGSize(width: 200, height: 126)
    static let titleHeight: CGFloat = 18
    static let cardPadding: CGFloat = 6
    static let cardSpacing: CGFloat = 8
    static let panelPadding: CGFloat = 10

    private static let gapFromDock: CGFloat = 6
    private static let screenMargin: CGFloat = 8

    static func edge(ofIcon iconFrame: CGRect, on screenFrame: CGRect) -> DockEdge {
        let distanceToBottom = iconFrame.midY - screenFrame.minY
        let distanceToLeft = iconFrame.midX - screenFrame.minX
        let distanceToRight = screenFrame.maxX - iconFrame.midX

        if distanceToBottom <= min(distanceToLeft, distanceToRight) { return .bottom }
        return distanceToLeft < distanceToRight ? .left : .right
    }

    /// Thumbnails shrink when there are too many to fit at full size.
    init(windowCount: Int, edge: DockEdge, screenFrame: CGRect) {
        self.edge = edge
        let cardCount = CGFloat(max(1, windowCount))
        let cardExtraWidth = Self.cardPadding * 2
        let cardExtraHeight = Self.cardPadding * 2 + Self.titleHeight
        let spacingAndPadding = Self.cardSpacing * (cardCount - 1) + Self.panelPadding * 2 + Self.screenMargin * 2
        var thumbnail = Self.largestThumbnailSize

        if edge == .bottom {
            let widestFitting = (screenFrame.width - spacingAndPadding) / cardCount - cardExtraWidth
            thumbnail.width = min(thumbnail.width, widestFitting)
            thumbnail.height = thumbnail.width * Self.largestThumbnailSize.height / Self.largestThumbnailSize.width
        } else {
            // Leave room for the menu bar as well
            let tallestFitting = (screenFrame.height - 40 - spacingAndPadding) / cardCount - cardExtraHeight
            thumbnail.height = min(thumbnail.height, tallestFitting)
            thumbnail.width = thumbnail.height * Self.largestThumbnailSize.width / Self.largestThumbnailSize.height
        }
        thumbnailSize = CGSize(width: floor(thumbnail.width), height: floor(thumbnail.height))

        let cardWidth = thumbnailSize.width + cardExtraWidth
        let cardHeight = thumbnailSize.height + cardExtraHeight
        let rowLength = { (cardLength: CGFloat) in
            cardLength * cardCount + Self.cardSpacing * (cardCount - 1) + Self.panelPadding * 2
        }
        panelSize = edge == .bottom
            ? CGSize(width: rowLength(cardWidth), height: cardHeight + Self.panelPadding * 2)
            : CGSize(width: cardWidth + Self.panelPadding * 2, height: rowLength(cardHeight))
    }

    /// Lined up with the icon, just clear of the Dock. The visible part of the
    /// screen ends where the Dock begins; a hidden Dock takes no space from it,
    /// so then the icon marks the edge.
    func panelFrame(nextToIcon iconFrame: CGRect, on screenFrame: CGRect, visibleScreenFrame: CGRect) -> CGRect {
        var origin: CGPoint
        switch edge {
        case .bottom:
            let dockTop = max(iconFrame.maxY, visibleScreenFrame.minY)
            origin = CGPoint(x: iconFrame.midX - panelSize.width / 2, y: dockTop + Self.gapFromDock)
        case .left:
            let dockRight = max(iconFrame.maxX, visibleScreenFrame.minX)
            origin = CGPoint(x: dockRight + Self.gapFromDock, y: iconFrame.midY - panelSize.height / 2)
        case .right:
            let dockLeft = min(iconFrame.minX, visibleScreenFrame.maxX)
            origin = CGPoint(x: dockLeft - Self.gapFromDock - panelSize.width, y: iconFrame.midY - panelSize.height / 2)
        }
        origin.x = max(screenFrame.minX + Self.screenMargin, min(origin.x, screenFrame.maxX - Self.screenMargin - panelSize.width))
        origin.y = max(screenFrame.minY + Self.screenMargin, min(origin.y, screenFrame.maxY - Self.screenMargin - panelSize.height))
        return CGRect(origin: origin, size: panelSize)
    }
}

struct DockPreviewView: View {
    let appName: String
    let appIcon: NSImage?
    let windowPreviews: [DockWindowPreview]
    let layout: DockPreviewLayout
    /// Called with nil when the app has no window to show and its card is clicked.
    let onSelect: (DockWindowPreview?) -> Void

    var body: some View {
        let cards = Group {
            if windowPreviews.isEmpty {
                DockPreviewCard(title: "No open windows", image: nil, appIcon: appIcon, thumbnailSize: layout.thumbnailSize) {
                    onSelect(nil)
                }
            } else {
                ForEach(windowPreviews) { windowPreview in
                    DockPreviewCard(
                        title: windowPreview.title.isEmpty ? appName : windowPreview.title,
                        image: windowPreview.image,
                        appIcon: appIcon,
                        thumbnailSize: layout.thumbnailSize
                    ) {
                        onSelect(windowPreview)
                    }
                }
            }
        }

        Group {
            if layout.edge == .bottom {
                HStack(spacing: DockPreviewLayout.cardSpacing) { cards }
            } else {
                VStack(spacing: DockPreviewLayout.cardSpacing) { cards }
            }
        }
        .padding(DockPreviewLayout.panelPadding)
        .frame(width: layout.panelSize.width, height: layout.panelSize.height)
        .background(
            RoundedRectangle(cornerRadius: DS.CornerRadius.panelCard, style: .continuous)
                .fill(Color.black)
        )
    }
}

private struct DockPreviewCard: View {
    let title: String
    let image: NSImage?
    let appIcon: NSImage?
    let thumbnailSize: CGSize
    let onClick: () -> Void

    @State private var isHovering = false

    var body: some View {
        Button(action: onClick) {
            VStack(spacing: 0) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(DS.Colors.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(width: thumbnailSize.width, height: DockPreviewLayout.titleHeight)

                // A ZStack keeps its size even with neither picture nor icon
                ZStack {
                    Color.clear
                    if let image {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                    } else if let appIcon {
                        Image(nsImage: appIcon)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .padding(thumbnailSize.height * 0.22)
                    }
                }
                .frame(width: thumbnailSize.width, height: thumbnailSize.height)
            }
            .padding(DockPreviewLayout.cardPadding)
            .background(
                RoundedRectangle(cornerRadius: DS.CornerRadius.large, style: .continuous)
                    .fill(isHovering ? Color.white.opacity(0.16) : DS.Colors.panelCard)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerCursor()
        .onHover { isHovering = $0 }
        .accessibilityLabel(title)
    }
}
