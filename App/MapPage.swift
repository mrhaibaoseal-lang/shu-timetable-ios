import SwiftUI

extension Campus {
    static let local: Campus? = {
        guard let url = Bundle.main.url(forResource: "campus", withExtension: "json"),
            let data = try? Data(contentsOf: url)
        else { return nil }
        return try? JSONDecoder().decode(Campus.self, from: data)
    }()
}

struct MapPage: View {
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
        if let campus = Campus.local {
            ZoomMap(image: Image("campus-map.jpg"), node: node, zoom: $zoom, offset: $offset)
                .aspectRatio(875 / 775.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 20)).padding(.horizontal, 14)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let n = node {
                        Text(n.name).font(.title3.bold())
                        let detail = campus.resolve(store.room).detail
                        if detail != n.name { Text(detail).foregroundStyle(Color.ice) }
                        Label("山洞口出發約 \(n.walkMins) 分鐘", systemImage: "figure.walk").font(.subheadline.bold())
                        Text(n.walk)
                        Text(n.floors).font(.footnote).foregroundStyle(.secondary)
                    } else if !store.room.isEmpty {
                        Text(campus.resolve(store.room).detail).foregroundStyle(Color.ice)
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
        } else {
            ContentUnavailableView("地圖資料無法開啟", systemImage: "map")
        }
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
                image.resizable().frame(width: size.width, height: size.height)
                if let n = node {
                    Path { path in
                        for (i, p) in n.route.enumerated() {
                            let point = CGPoint(
                                x: size.width * CGFloat(p[0]) / 875, y: size.height * CGFloat(p[1]) / 775)
                            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
                        }
                    }.stroke(.blue, style: StrokeStyle(lineWidth: 3 / scale, lineCap: .round, dash: [5, 3]))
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
            .overlay(alignment: .bottomTrailing) {
                HStack {
                    Button("全圖", systemImage: "arrow.down.right.and.arrow.up.left") {
                        zoom = 1
                        offset = .zero
                    }
                    Button("定位", systemImage: "scope") { focus(size) }.disabled(node == nil)
                }.labelStyle(.iconOnly).buttonStyle(.borderedProminent).padding(8)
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
