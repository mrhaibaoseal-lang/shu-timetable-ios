import SwiftUI
import UIKit

extension Campus {
    static let local: Campus? = {
        guard let url = Bundle.main.url(forResource: "campus", withExtension: "json"),
            let data = try? Data(contentsOf: url)
        else { return nil }
        return try? JSONDecoder().decode(Campus.self, from: data)
    }()
}

struct MapPage: View {
    private static let mapImage: UIImage? = {
        guard let url = Bundle.main.url(forResource: "campus-map", withExtension: "jpg"),
            let bytes = try? Data(contentsOf: url), let image = UIImage(data: bytes)
        else { return nil }
        return image.withRenderingMode(.alwaysOriginal)
    }()

    @Bindable var store: Store
    @State private var zoom: CGFloat = 1
    @State private var offset = CGSize.zero
    @FocusState private var typing: Bool
    private var node: Landmark? { Campus.local?.resolve(store.room).node }
    var body: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("搜尋教室、大樓或地標", text: $store.room)
                .textInputAutocapitalization(.characters).autocorrectionDisabled().focused($typing)
                .submitLabel(.search).onSubmit { typing = false }
            if !store.room.isEmpty {
                Button("清除", systemImage: "xmark.circle.fill") {
                    store.room = ""
                    typing = false
                }.labelStyle(.iconOnly)
            }
        }.panel().padding(.horizontal, 18)
        GeometryReader { area in
            let ratio: CGFloat = 875.0 / 775.0
            let width = max(1, min(area.size.width - 32, area.size.height * 0.60 * ratio))
            VStack(spacing: 14) {
                if let image = Self.mapImage {
                    ZoomMap(image: Image(uiImage: image), node: node, zoom: $zoom, offset: $offset)
                        .frame(width: width, height: width / ratio)
                        .clipShape(RoundedRectangle(cornerRadius: 20))
                } else {
                    Label("無法讀取校園底圖，仍可查詢教室與步行路線。", systemImage: "photo.badge.exclamationmark")
                        .panel().padding(.horizontal, 16)
                }
                if let campus = Campus.local {
                    locations(campus)
                } else {
                    Text("無法讀取地標資料，仍可縮放查看全圖。").foregroundStyle(.secondary)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    private func locations(_ campus: Campus) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let n = node {
                    Text(n.name).font(.title3.bold())
                    let detail = campus.resolve(store.room).detail
                    if detail != n.name { Text(detail).foregroundStyle(.secondary) }
                    Label("山洞口出發約 \(n.walkMins) 分鐘", systemImage: "figure.walk").font(.subheadline.bold())
                    Text(n.walk)
                    Text(n.floors).font(.footnote).foregroundStyle(.secondary)
                } else if !store.room.isEmpty {
                    Text(campus.resolve(store.room).detail).foregroundStyle(.secondary)
                }
                let rooms = Set((store.term?.on(store.date) ?? []).map(\.room).filter { !$0.isEmpty }).sorted()
                if !rooms.isEmpty {
                    Text("當日教室").font(.headline)
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(rooms, id: \.self) { name in
                                Button(name) {
                                    store.room = name
                                    typing = false
                                }.buttonStyle(.bordered)
                            }
                        }
                    }
                }
                Text("校園地標").font(.headline)
                ForEach(
                    campus.nodes.filter {
                        store.room.clean.isEmpty || $0.name.localizedCaseInsensitiveContains(store.room.clean)
                            || $0.id == node?.id
                    }
                ) { n in
                    Button {
                        store.room = n.code
                        typing = false
                    } label: {
                        HStack {
                            Text(n.num).monospacedDigit()
                            Text(n.name)
                            Spacer()
                            Image(systemName: "scope")
                        }
                    }.padding(.vertical, 4)
                }
            }.panel().padding(.horizontal, 16)
        }.scrollDismissesKeyboard(.immediately)
    }
}

struct ZoomMap: View {
    let image: Image
    let node: Landmark?
    @Binding var zoom: CGFloat
    @Binding var offset: CGSize
    @GestureState private var pinch: CGFloat = 1
    @GestureState private var drag = CGSize.zero
    var body: some View {
        GeometryReader { g in
            let size = g.size
            let scale = min(5, max(1, zoom * pinch))
            let move = limit(CGSize(width: offset.width + drag.width, height: offset.height + drag.height), size, scale)
            ZStack(alignment: .topLeading) {
                image.resizable().scaledToFit().frame(width: size.width, height: size.height)
                    .accessibilityLabel("世新大學校園圖")
                if let n = node {
                    let route = Path { path in
                        for (i, p) in n.route.enumerated() {
                            let point = CGPoint(
                                x: size.width * CGFloat(p[0]) / 875, y: size.height * CGFloat(p[1]) / 775)
                            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                        }
                    }
                    route.stroke(.white, style: StrokeStyle(lineWidth: 5 / scale, lineCap: .round))
                    route.stroke(.black, style: StrokeStyle(lineWidth: 3 / scale, lineCap: .round, dash: [5, 3]))
                    Circle().fill(.red).stroke(.white, lineWidth: 2 / scale).frame(
                        width: 18 / scale, height: 18 / scale
                    ).shadow(radius: 2)
                        .position(x: size.width * CGFloat(n.pinX) / 875, y: size.height * CGFloat(n.pinY) / 775)
                }
            }
            .scaleEffect(scale).offset(move)
            .frame(width: size.width, height: size.height).contentShape(Rectangle()).clipped()
            .gesture(
                MagnifyGesture().updating($pinch) { v, state, _ in state = v.magnification }.onEnded { v in
                    zoom = min(5, max(1, zoom * v.magnification))
                    offset = limit(offset, size, zoom)
                }
            )
            .simultaneousGesture(
                DragGesture().updating($drag) { v, state, _ in state = v.translation }.onEnded { v in
                    offset = limit(
                        CGSize(width: offset.width + v.translation.width, height: offset.height + v.translation.height),
                        size, zoom)
                }
            )
            .onChange(of: node?.id, initial: true) { _, _ in focus(size) }
            .onChange(of: size) { _, newSize in
                if node != nil { focus(newSize) }
            }
            .overlay(alignment: .bottomTrailing) {
                HStack {
                    Button("全圖", systemImage: "arrow.down.right.and.arrow.up.left") {
                        zoom = 1
                        offset = .zero
                    }
                    Button("定位", systemImage: "scope") { focus(size) }.disabled(node == nil)
                }.labelStyle(.iconOnly).buttonStyle(.borderedProminent).foregroundStyle(.black).padding(8)
            }
        }
    }
    private func limit(_ delta: CGSize, _ size: CGSize, _ scale: CGFloat) -> CGSize {
        let x = size.width * (scale - 1) / 2
        let y = size.height * (scale - 1) / 2
        return CGSize(width: min(x, max(-x, delta.width)), height: min(y, max(-y, delta.height)))
    }
    private func focus(_ size: CGSize) {
        guard let node else {
            zoom = 1
            offset = .zero
            return
        }
        zoom = 2.2
        let x = CGFloat(0.5 - node.pinX / 875) * size.width * zoom
        let y = CGFloat(0.5 - node.pinY / 775) * size.height * zoom
        offset = limit(CGSize(width: x, height: y), size, zoom)
    }
}
