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

                if viewModel.items.isEmpty {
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
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(spacing: LauncherViewModel.Layout.rowSpacing) {
                    ForEach(Array(viewModel.items.enumerated()), id: \.element.id) { index, item in
                        rowView(for: item, isSelected: index == viewModel.selectedIndex)
                            .id(item.id)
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
            .frame(height: viewModel.listHeight)
            .onChange(of: viewModel.selectedIndex) { _, newIndex in
                if viewModel.items.indices.contains(newIndex) {
                    proxy.scrollTo(viewModel.items[newIndex].id, anchor: .center)
                }
            }
        }
    }

    @ViewBuilder
    private func rowView(for item: LauncherItem, isSelected: Bool) -> some View {
        switch item {
        case .calculator(let calcResult):
            CalculatorResultRow(result: calcResult, isSelected: isSelected)
                .equatable()
        case .app(let result):
            LauncherResultRow(
                result: result,
                icon: iconCache.icon(for: result.app),
                isSelected: isSelected,
                showFolderSubtitle: viewModel.duplicateDisplayNames.contains(result.app.displayName)
            )
            .equatable()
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
            if viewModel.isCalculatorSelected {
                keyHint("↩", label: "Copy Result")
            } else {
                keyHint("↩", label: "Open")
                keyHint("⌘↩", label: "Reveal in Finder")
                if viewModel.canQuitSelectedApp {
                    keyHint("⌘Q", label: "Quit")
                }
                if viewModel.canTrashSelectedApp {
                    keyHint("⌘⌫", label: "Move to Trash")
                }
            }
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

private struct LauncherResultRow: View, @preconcurrency Equatable {
    let result: SearchResult
    let icon: NSImage
    let isSelected: Bool
    let showFolderSubtitle: Bool

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.isSelected == rhs.isSelected
            && lhs.showFolderSubtitle == rhs.showFolderSubtitle
            && lhs.icon === rhs.icon
            && lhs.result == rhs.result
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 1) {
                if result.matchedRanges.isEmpty {
                    Text(result.app.displayName)
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                } else {
                    Text(highlightedTitle)
                        .font(.system(size: 15, weight: .regular))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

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

private struct CalculatorResultRow: View, @preconcurrency Equatable {
    let result: CalculatorResult
    let isSelected: Bool

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.isSelected == rhs.isSelected && lhs.result == rhs.result
    }

    var body: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.accentColor.opacity(0.16))
                Image(systemName: "plus.forwardslash.minus")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
            .frame(width: 32, height: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(result.formattedValue)
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)

                Text(result.expression)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if isSelected {
                Text("Copy")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.primary.opacity(0.08), in: Capsule())
            }
        }
        .padding(.horizontal, 12)
        .frame(height: LauncherViewModel.Layout.calculatorRowHeight)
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
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(result.expression) equals \(result.formattedValue)")
        .accessibilityHint("Press Return to copy result")
    }
}
