import SwiftUI
import SkiMapCore

/// 半屏路线规划面板：搜索（雪道/缆车/地标）+ 地图点选结果 + 规划结果
struct RoutePlanSheet: View {
    let pkg: ResortPackage
    let planner: RoutePlanner
    var onNavigate: () -> Void
    var onPickOnMap: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var entries: [SearchEntry] = []
    @State private var target: PickTarget = .start

    enum PickTarget: String, CaseIterable, Identifiable {
        case start = "起点"
        case end = "终点"
        var id: String { rawValue }
    }

    private var matched: [SearchEntry] {
        MapSearch.match(query, entries: entries, limit: 40)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                summary
                targetPicker
                searchField
                Divider()
                resultList
                footer
            }
            .navigationTitle("规划路线")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
        .onAppear {
            if entries.isEmpty { entries = MapSearch.entries(pkg: pkg) }
            if planner.hasStart && !planner.hasEnd { target = .end }
        }
    }

    // MARK: - 起终点摘要

    private var summary: some View {
        HStack(spacing: 10) {
            pointChip(title: "起点", value: planner.startHit?.name,
                      color: Color(red: 0.10, green: 0.45, blue: 0.95)) {
                planner.startHit = nil
                planner.result = nil
            }
            pointChip(title: "终点", value: planner.endHit?.name,
                      color: Color(red: 0.90, green: 0.35, blue: 0.15)) {
                planner.endHit = nil
                planner.result = nil
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    private func pointChip(title: String, value: String?, color: Color,
                           onClear: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 10)).foregroundStyle(.secondary)
                Text(value ?? "未选").font(.system(size: 13, weight: .medium))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if value != nil {
                Button {
                    onClear()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color(white: 0.95), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: - 选点目标

    private var targetPicker: some View {
        Picker("设置到", selection: $target) {
            ForEach(PickTarget.allCases) { t in
                Text("设为\(t.rawValue)").tag(t)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal, 14)
        .padding(.bottom, 6)
    }

    // MARK: - 搜索框

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("搜索雪道名、缆车或地标", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .font(.system(size: 14))
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Color(white: 0.95), in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 14)
        .padding(.bottom, 8)
    }

    // MARK: - 结果列表

    private var resultList: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(matched) { entry in
                    Button {
                        pick(entry)
                    } label: {
                        HStack(spacing: 10) {
                            icon(for: entry)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.name)
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundStyle(.primary)
                                Text(entry.subtitle)
                                    .font(.system(size: 11))
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "plus.circle")
                                .foregroundStyle(target == .start ? .blue : .orange)
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider().padding(.leading, 46)
                }
                if matched.isEmpty {
                    Text("没有匹配项，试试更短的关键词")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 24)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func icon(for entry: SearchEntry) -> some View {
        let tint: Color
        let symbol: String
        switch entry.kind {
        case "lift":
            tint = Color(red: 0.90, green: 0.47, blue: 0.10)
            symbol = "cablecar"
        case "poi":
            tint = PoiCategory.from(entry.category).tint
            symbol = "mappin.circle"
        default:
            tint = PisteDifficulty.from(entry.difficulty).color
            symbol = "figure.skiing.downhill"
        }
        return RoundedRectangle(cornerRadius: 7)
            .fill(tint.opacity(0.16))
            .frame(width: 26, height: 26)
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(tint))
    }

    // MARK: - 底部：结果 / 开始导航

    @ViewBuilder
    private var footer: some View {
        VStack(spacing: 8) {
            if let result = planner.result {
                switch result {
                case .success(let r):
                    HStack {
                        Label(String(format: "%.1f km · 约 %.0f 分钟",
                                     r.totalM / 1000, r.totalSec / 60),
                              systemImage: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.green)
                        Spacer()
                        Text("\(r.legs.count) 段").font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        onNavigate()
                        dismiss()
                    } label: {
                        Label("开始导航", systemImage: "location.north.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                case .failure:
                    HStack {
                        Image(systemName: "xmark.circle")
                        Text(planner.failText ?? "规划失败")
                        Spacer()
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(.red)
                }
            } else {
                Button {
                    onPickOnMap()
                    dismiss()
                } label: {
                    Label("回到地图点选", systemImage: "hand.tap")
                        .font(.system(size: 13, weight: .medium))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial)
    }

    private func pick(_ entry: SearchEntry) {
        if target == .start {
            planner.setPoint(entry, asStart: true)
            target = .end
        } else {
            planner.setPoint(entry, asStart: false)
        }
    }
}
