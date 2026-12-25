import AppKit
import SwiftUI

struct LauncherView: View {
    @Bindable var viewModel: LauncherViewModel
    let iconCache: IconCache

    var body: some View {
        VStack(spacing: 0) {
            searchBar

            if viewModel.hasQuery {
                Divider()
                    .opacity(0.25)

                if viewModel.results.isEmpty {
                    emptyStateView
                } else {
                    resultsList
                    Divider()
                        .opacity(0.25)
                    footerBar
                }
            }
        }
        .frame(width: LauncherViewModel.Layout.panelWidth, alignment: .top)
    }

    private var searchBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 24)

            LauncherSearchField(
                text: $viewModel.query,
                focusGeneration: viewModel.focusGeneration,
                onMoveUp: { viewModel.moveSelectionUp() },
                onMoveDown: { viewModel.moveSelectionDown() },
                onLaunch: { viewModel.launchSelected() },
                onRevealInFinder: { viewModel.revealSelectedInFinder() },
                onDismiss: { viewModel.dismiss() }
            )

            if !viewModel.query.isEmpty {
                Button {
                    viewModel.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 18)
        .frame(height: LauncherViewModel.Layout.searchBarHeight)
    }

    private var resultsList: some View {
        let visibleCount = min(viewModel.results.count, LauncherViewModel.Layout.maxVisibleRows)
        let listHeight = CGFloat(visibleCount) * LauncherViewModel.Layout.rowHeight
            + CGFloat(max(0, visibleCount - 1)) * LauncherViewModel.Layout.rowSpacing
            + LauncherViewModel.Layout.listVerticalPadding

        return ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: LauncherViewModel.Layout.rowSpacing) {
                    ForEach(Array(viewModel.results.enumerated()), id: \.element.id) { index, result in
                        LauncherResultRow(
                            result: result,
                            icon: iconCache.icon(for: result.app),
                            isSelected: index == viewModel.selectedIndex,
                            showFolderSubtitle: viewModel.duplicateDisplayNames.contains(result.app.displayName)
                        )
                        .id(result.id)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            let reveal = NSEvent.modifierFlags.contains(.command)
                            viewModel.activateResult(at: index, revealInFinder: reveal)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, LauncherViewModel.Layout.listVerticalPadding / 2)
            }
            .frame(height: listHeight)
            .onChange(of: viewModel.selectedIndex) { _, newIndex in
                if viewModel.results.indices.contains(newIndex) {
                    proxy.scrollTo(viewModel.results[newIndex].id, anchor: .center)
                }
            }
        }
    }

    private var emptyStateView: some View {
        HStack {
            Spacer()
            Text("No matching applications")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
            Spacer()
        }
        .frame(height: LauncherViewModel.Layout.emptyStateHeight)
    }

    private var footerBar: some View {
        HStack(spacing: 16) {
            keyHint("↩", label: "Open")
            keyHint("⌘↩", label: "Reveal in Finder")
            Spacer()
            keyHint("⎋", label: "Close")
        }
        .padding(.horizontal, 18)
        .frame(height: LauncherViewModel.Layout.footerHeight)
        .foregroundStyle(.secondary)
    }

    private func keyHint(_ keys: String, label: String) -> some View {
        HStack(spacing: 5) {
            Text(keys)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
            Text(label)
                .font(.system(size: 11))
        }
    }
}

private struct LauncherResultRow: View {
    let result: SearchResult
    let icon: NSImage
    let isSelected: Bool
    let showFolderSubtitle: Bool

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 1) {
                Text(highlightedTitle)
                    .font(.system(size: 15, weight: .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                if showFolderSubtitle {
                    Text(result.app.parentFolderName)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            if isSelected {
                Text("Open")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.primary.opacity(0.08), in: Capsule())
            }
        }
        .padding(.horizontal, 12)
        .frame(height: LauncherViewModel.Layout.rowHeight)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.accentColor.opacity(0.22))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(.primary.opacity(0.12), lineWidth: 0.5)
                    )
            }
        }
    }

    private var highlightedTitle: AttributedString {
        var attributed = AttributedString(result.app.displayName)
        for range in result.matchedRanges {
            if let attrRange = Range(range, in: attributed) {
                attributed[attrRange].font = .system(size: 15, weight: .semibold)
            }
        }
        return attributed
    }
}
