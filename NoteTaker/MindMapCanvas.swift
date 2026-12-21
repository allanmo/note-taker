import AppKit
import SwiftUI

// MARK: - Layout do mapa mental (raiz no centro, ramos à esquerda e à direita)

struct MindMapLayout {
    struct Node: Identifiable {
        let id: String
        let frame: CGRect
        let kind: Kind
        let branchIndex: Int
        enum Kind { case root, branch, point }
    }

    struct Edge: Identifiable {
        let id: String
        let from: CGPoint
        let to: CGPoint
        let branchIndex: Int
    }

    var nodes: [Node] = []
    var edges: [Edge] = []
    var size: CGSize = .zero

    static let rootSize = CGSize(width: 260, height: 0) // altura calculada pelo texto
    static let branchWidth: CGFloat = 220
    static let pointWidth: CGFloat = 260
    static let gapRootBranch: CGFloat = 90
    static let gapBranchPoint: CGFloat = 70
    static let pointSpacing: CGFloat = 12
    static let branchSpacing: CGFloat = 36
    static let margin: CGFloat = 60

    static let rootFont = NSFont.systemFont(ofSize: 16, weight: .semibold)
    static let branchFont = NSFont.systemFont(ofSize: 14, weight: .semibold)
    static let pointFont = NSFont.systemFont(ofSize: 13)
    static let subFont = NSFont.systemFont(ofSize: 11.5)

    static func textHeight(_ text: String, font: NSFont, width: CGFloat) -> CGFloat {
        let rect = (text as NSString).boundingRect(
            with: CGSize(width: width, height: .greatestFiniteMagnitude),
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: font]
        )
        return ceil(rect.height)
    }

    /// Altura do cartão de um ponto (texto + sub-bullets + paddings).
    static func pointHeight(_ p: MindMap.Point) -> CGFloat {
        let inner = pointWidth - 24
        var h = textHeight(p.text + (p.fromNotes ? " ✍️" : ""), font: pointFont, width: inner - 18)
        for s in p.sub { h += 3 + textHeight("– " + s, font: subFont, width: inner - 18) }
        if !p.time.isEmpty || p.isNew { h += 16 }
        return h + 24
    }

    static func branchHeight(_ b: MindMap.Branch) -> CGFloat {
        textHeight(b.topic, font: branchFont, width: branchWidth - 28) + 22
    }

    init(map: MindMap) {
        let rootTextH = Self.textHeight(map.centralQuestion.isEmpty ? "Aula" : map.centralQuestion,
                                        font: Self.rootFont, width: Self.rootSize.width - 36)
        let rootSize = CGSize(width: Self.rootSize.width, height: max(90, rootTextH + 36))

        // Altura de cada bloco (ramo + seus pontos)
        let blockHeights: [CGFloat] = map.branches.map { b in
            let pts = b.points.map(Self.pointHeight).reduce(0, +) + CGFloat(max(0, b.points.count - 1)) * Self.pointSpacing
            return max(Self.branchHeight(b), pts)
        }

        // Distribui os ramos entre direita e esquerda, equilibrando a altura
        var right: [Int] = [], left: [Int] = []
        var hR: CGFloat = 0, hL: CGFloat = 0
        for i in map.branches.indices {
            if hR <= hL { right.append(i); hR += blockHeights[i] + Self.branchSpacing }
            else { left.append(i); hL += blockHeights[i] + Self.branchSpacing }
        }
        let sideHeight = max(hR, hL, rootSize.height)
        let halfWidth = rootSize.width / 2 + Self.gapRootBranch + Self.branchWidth + Self.gapBranchPoint + Self.pointWidth
        size = CGSize(width: 2 * halfWidth + 2 * Self.margin, height: sideHeight + 2 * Self.margin)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)

        nodes.append(Node(id: "root",
                          frame: CGRect(x: center.x - rootSize.width / 2, y: center.y - rootSize.height / 2,
                                        width: rootSize.width, height: rootSize.height),
                          kind: .root, branchIndex: -1))

        func place(side indices: [Int], total: CGFloat, direction: CGFloat) -> ([Node], [Edge]) {
            var nodes: [Node] = []
            var edges: [Edge] = []
            var y = center.y - (total - Self.branchSpacing) / 2
            for i in indices {
                let b = map.branches[i]
                let block = blockHeights[i]
                let bh = Self.branchHeight(b)
                let bx = direction > 0
                    ? center.x + rootSize.width / 2 + Self.gapRootBranch
                    : center.x - rootSize.width / 2 - Self.gapRootBranch - Self.branchWidth
                let bFrame = CGRect(x: bx, y: y + block / 2 - bh / 2, width: Self.branchWidth, height: bh)
                nodes.append(Node(id: "b\(i)", frame: bFrame, kind: .branch, branchIndex: i))
                edges.append(Edge(id: "e-root-\(i)",
                                  from: CGPoint(x: center.x + direction * rootSize.width / 2, y: center.y),
                                  to: CGPoint(x: direction > 0 ? bFrame.minX : bFrame.maxX, y: bFrame.midY),
                                  branchIndex: i))

                let ptsTotal = b.points.map(Self.pointHeight).reduce(0, +) + CGFloat(max(0, b.points.count - 1)) * Self.pointSpacing
                var py = y + block / 2 - ptsTotal / 2
                for (j, p) in b.points.enumerated() {
                    let ph = Self.pointHeight(p)
                    let px = direction > 0 ? bFrame.maxX + Self.gapBranchPoint : bFrame.minX - Self.gapBranchPoint - Self.pointWidth
                    let pFrame = CGRect(x: px, y: py, width: Self.pointWidth, height: ph)
                    nodes.append(Node(id: "p\(i)-\(j)", frame: pFrame, kind: .point, branchIndex: i))
                    edges.append(Edge(id: "e-\(i)-\(j)",
                                      from: CGPoint(x: direction > 0 ? bFrame.maxX : bFrame.minX, y: bFrame.midY),
                                      to: CGPoint(x: direction > 0 ? pFrame.minX : pFrame.maxX, y: pFrame.midY),
                                      branchIndex: i))
                    py += ph + Self.pointSpacing
                }
                y += block + Self.branchSpacing
            }
            return (nodes, edges)
        }
        let r = place(side: right, total: hR, direction: 1)
        let l = place(side: left, total: hL, direction: -1)
        nodes += r.0 + l.0
        edges += r.1 + l.1
    }
}

// MARK: - Mapa com zoom

struct MindMapCanvas: View {
    let map: MindMap
    /// Pontos que eram novos na atualização anterior (aparecem com destaque mais fraco).
    let previouslyNew: Set<String>

    @State private var zoom: CGFloat = 0.8
    @State private var pinchStart: CGFloat?
    /// Liga o "ajustar à tela": o zoom acompanha o crescimento do mapa.
    /// Desliga sozinho quando você mexe no zoom; o botão ⤢ liga de novo.
    @State private var autoFit = true
    @State private var viewport: CGSize = .zero

    static let palette: [Color] = [.blue, .orange, .green, .purple, .pink, .teal, .brown, .indigo]

    var body: some View {
        let layout = MindMapLayout(map: map)
        ZStack(alignment: .bottomTrailing) {
            GeometryReader { geo in
            ScrollView([.horizontal, .vertical]) {
                ZStack(alignment: .topLeading) {
                    Canvas { context, _ in
                        for edge in layout.edges {
                            var path = Path()
                            path.move(to: edge.from)
                            let dx = (edge.to.x - edge.from.x) * 0.5
                            path.addCurve(to: edge.to,
                                          control1: CGPoint(x: edge.from.x + dx, y: edge.from.y),
                                          control2: CGPoint(x: edge.to.x - dx, y: edge.to.y))
                            let color = Self.palette[edge.branchIndex % Self.palette.count]
                            let focus = map.branches[edge.branchIndex].inFocus
                            context.stroke(path, with: .color(color.opacity(focus ? 0.95 : 0.6)),
                                           lineWidth: focus ? 3.5 : 2)
                        }
                    }
                    .frame(width: layout.size.width, height: layout.size.height)

                    ForEach(layout.nodes) { node in
                        nodeView(node)
                            .frame(width: node.frame.width, height: node.frame.height)
                            .offset(x: node.frame.minX, y: node.frame.minY)
                    }
                }
                .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
                .scaleEffect(zoom, anchor: .topLeading)
                .frame(width: layout.size.width * zoom, height: layout.size.height * zoom, alignment: .topLeading)
                // Quando o mapa cabe na tela, fica centralizado
                .frame(minWidth: geo.size.width, minHeight: geo.size.height)
            }
            .defaultScrollAnchor(.center)
            .gesture(
                MagnifyGesture()
                    .onChanged { value in
                        autoFit = false
                        if pinchStart == nil { pinchStart = zoom }
                        zoom = clamp((pinchStart ?? zoom) * value.magnification)
                    }
                    .onEnded { _ in pinchStart = nil }
            )
            .onAppear { viewport = geo.size; fit(layout.size, animated: false) }
            .onChange(of: geo.size) { viewport = geo.size; fit(layout.size, animated: false) }
            .onChange(of: layout.size) { fit(layout.size, animated: true) }
            }

            zoomControls.padding(10)
        }
        .background(Color(nsColor: .textBackgroundColor))
    }

    private var zoomControls: some View {
        HStack(spacing: 2) {
            Button { autoFit = false; zoom = clamp(zoom / 1.2) } label: { Image(systemName: "minus.magnifyingglass") }
                .keyboardShortcut("-", modifiers: .command)
            Text("\(Int(zoom * 100))%").font(.caption.monospacedDigit()).frame(width: 44)
            Button { autoFit = false; zoom = clamp(zoom * 1.2) } label: { Image(systemName: "plus.magnifyingglass") }
                .keyboardShortcut("=", modifiers: .command)
            Button {
                autoFit = true
                fit(MindMapLayout(map: map).size, animated: true)
            } label: {
                Image(systemName: autoFit ? "arrow.up.left.and.arrow.down.right.circle.fill" : "arrow.up.left.and.arrow.down.right.circle")
            }
            .help(autoFit ? "Ajustando à tela automaticamente conforme o mapa cresce" : "Ajustar à tela (e voltar a acompanhar o mapa)")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
    }

    private func clamp(_ z: CGFloat) -> CGFloat { min(max(z, 0.2), 2.5) }

    /// Zoom que faz o mapa inteiro caber na área visível (sem passar de 110%).
    private func fit(_ content: CGSize, animated: Bool) {
        guard autoFit, viewport.width > 0, viewport.height > 0, content.width > 0, content.height > 0 else { return }
        let target = clamp(min(viewport.width / content.width, viewport.height / content.height, 1.1) * 0.97)
        if animated {
            withAnimation(.easeInOut(duration: 0.6)) { zoom = target }
        } else {
            zoom = target
        }
    }

    @ViewBuilder
    private func nodeView(_ node: MindMapLayout.Node) -> some View {
        switch node.kind {
        case .root:
            Text(map.centralQuestion.isEmpty ? "Aula" : map.centralQuestion)
                .font(.system(size: 16, weight: .semibold))
                .multilineTextAlignment(.center)
                .padding(18)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: 22).fill(Color.indigo.opacity(0.12)))
                .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.indigo.opacity(0.6), lineWidth: 2))

        case .branch:
            let b = map.branches[node.branchIndex]
            let color = Self.palette[node.branchIndex % Self.palette.count]
            Text(b.topic)
                .font(.system(size: 14, weight: .semibold))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Capsule().fill(color.opacity(b.inFocus ? 0.32 : 0.16)))
                .overlay(Capsule().stroke(color, lineWidth: b.inFocus ? 3 : 1.2))
                .shadow(color: b.inFocus ? color.opacity(0.55) : .clear, radius: 10)
                .overlay(alignment: .top) {
                    if b.inFocus {
                        Text("🔥 agora")
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6).padding(.vertical, 2)
                            .background(Capsule().fill(color))
                            .foregroundStyle(.white)
                            .offset(y: -12)
                    }
                }

        case .point:
            let parts = node.id.dropFirst().split(separator: "-").compactMap { Int($0) }
            let p = map.branches[parts[0]].points[parts[1]]
            let color = Self.palette[node.branchIndex % Self.palette.count]
            let wasNew = previouslyNew.contains(p.text)
            PointCard(point: p, color: color, isNew: p.isNew, wasNew: wasNew)
        }
    }
}

struct PointCard: View {
    let point: MindMap.Point
    let color: Color
    let isNew: Bool
    let wasNew: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(MindMap.icon(point.type)).font(.system(size: 11))
                Text(point.text + (point.fromNotes ? " ✍️" : ""))
                    .font(.system(size: 13))
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(point.sub.enumerated()), id: \.offset) { _, s in
                Text("– \(s)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 18)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !point.time.isEmpty || isNew {
                HStack(spacing: 6) {
                    if isNew {
                        Text("NOVO")
                            .font(.system(size: 9, weight: .bold))
                            .padding(.horizontal, 5).padding(.vertical, 1)
                            .background(Capsule().fill(Color.yellow))
                            .foregroundStyle(.black)
                    }
                    if !point.time.isEmpty {
                        Text(point.time).font(.caption2.monospacedDigit()).foregroundStyle(.tertiary)
                    }
                }
                .padding(.leading, 18)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isNew ? Color.yellow.opacity(0.22) : wasNew ? Color.yellow.opacity(0.09) : color.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isNew ? Color.yellow : color.opacity(0.35), lineWidth: isNew ? 2 : 1)
        )
        .opacity(isNew || wasNew ? 1 : 0.88)
    }
}
