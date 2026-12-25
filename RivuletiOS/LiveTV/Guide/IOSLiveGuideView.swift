// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// Copyright (C) 2025-2026 Bain Gurley

import SwiftUI
import UIKit

/// A moment picked above the guide. The count tells the same one picked again.
struct IOSGuideJump: Equatable {
    var period = GuidePeriod.now
    var count = 0
}

/// The programme grid. A UICollectionView virtualizes both axes; the channel
/// column, time ruler and now line are pinned supplementary views.
/// The window runs from two hours ago to the loaded guide (8 days at most).
struct IOSLiveGuideView: UIViewRepresentable {
    struct Actions {
        let play: (UnifiedChannel) -> Void
        let details: (LiveProgrammeSelection) -> Void
        let menu: (UnifiedChannel, UnifiedProgram?) -> UIMenu
    }

    let channels: [UnifiedChannel]
    let epg: [String: [UnifiedProgram]]
    /// Changes with `epg`, which is too big to compare.
    let epgRevision: Int
    let loadedThrough: Date?
    let recordingIds: Set<String>
    let jump: IOSGuideJump
    let actions: Actions
    /// A heading above a row, by the row's index in `channels`.
    var headings: [Int: String] = [:]
    /// Told as a scroll by hand goes from one period to another.
    var reached: (GuidePeriod) -> Void = { _ in }

    func makeCoordinator() -> IOSLiveGuideCoordinator { IOSLiveGuideCoordinator() }

    func makeUIView(context: Context) -> IOSLiveGuideContainer {
        let container = IOSLiveGuideContainer(coordinator: context.coordinator)
        context.coordinator.update(self)
        return container
    }

    func updateUIView(_ container: IOSLiveGuideContainer, context: Context) {
        context.coordinator.update(self)
    }
}

// MARK: - Metrics

private struct GuideMetrics {
    let rowHeight: CGFloat
    let channelWidth: CGFloat
    let rulerHeight: CGFloat
    let pointsPerMinute: CGFloat
    let headingHeight: CGFloat
    let gap: CGFloat = 3
    let radius: CGFloat = 8

    /// Size class, not orientation: a wider screen simply shows more time.
    init(traits: UITraitCollection) {
        let regular = traits.horizontalSizeClass == .regular
        let scale = min(UIFontMetrics.default.scaledValue(for: 1, compatibleWith: traits), 1.6)
        rowHeight = ((regular ? 84 : 66) * scale).rounded()
        channelWidth = ((regular ? 112 : 84) * min(scale, 1.3)).rounded()
        rulerHeight = (30 * min(scale, 1.4)).rounded()
        headingHeight = (44 * min(scale, 1.4)).rounded()
        pointsPerMinute = (regular ? 4.6 : 3.4) * min(scale, 1.4)
    }
}

private enum GuideFonts {
    static func font(_ style: UIFont.TextStyle, size: CGFloat, weight: UIFont.Weight) -> UIFont {
        UIFontMetrics(forTextStyle: style).scaledFont(for: .systemFont(ofSize: size, weight: weight), maximumPointSize: size * 1.6)
    }
}

// MARK: - Row build

/// One data snapshot the rows are built from. Value types only, so the build
/// runs off the main actor.
nonisolated struct IOSGuideSnapshot: Sendable {
    let channels: [UnifiedChannel]
    let epg: [String: [UnifiedProgram]]
    let recordingIds: Set<String>
    let start: Date
    let end: Date
    var headings: [Int: String] = [:]

    var totalMinutes: CGFloat { CGFloat(end.timeIntervalSince(start) / 60) }
}

nonisolated struct IOSGuideSpan: Sendable {
    let program: UnifiedProgram?
    let startMinute: CGFloat
    let minutes: CGFloat
}

/// A channel's spans. The programmes stay in the store's own array: a copy of each took 120 MB on a big lineup.
nonisolated struct IOSGuideRow: RandomAccessCollection, Sendable {
    struct Slot: Sendable {
        /// Its place in `programs`, or -1 for a channel with no guide.
        let program: Int32
        let startMinute: Float
        let minutes: Float
        /// Furthest end through this item. Unlike individual end times, this never decreases.
        let latestEndMinute: Float
    }

    let programs: [UnifiedProgram]
    let slots: [Slot]

    var startIndex: Int { 0 }
    var endIndex: Int { slots.count }

    subscript(index: Int) -> IOSGuideSpan {
        let slot = slots[index]
        return IOSGuideSpan(program: slot.program < 0 ? nil : programs[Int(slot.program)],
                            startMinute: CGFloat(slot.startMinute), minutes: CGFloat(slot.minutes))
    }
}

nonisolated enum IOSGuideRows {
    /// Spans clipped to the window. The store keeps each channel's guide sorted.
    static func build(_ snapshot: IOSGuideSnapshot) -> [IOSGuideRow] {
        let start = snapshot.start, end = snapshot.end
        let totalMinutes = Float(snapshot.totalMinutes)
        // No guide data: one block across the window, still tappable.
        let empty = IOSGuideRow(programs: [], slots: [.init(program: -1, startMinute: 0, minutes: totalMinutes, latestEndMinute: totalMinutes)])
        return snapshot.channels.map { channel in
            guard let programs = snapshot.epg[channel.id] else { return empty }
            var latestEnd: Float = 0
            let slots = programs.indices.compactMap { index -> IOSGuideRow.Slot? in
                let program = programs[index]
                guard program.endTime > start, program.startTime < end else { return nil }
                let from = max(program.startTime, start)
                let minutes = Float(min(program.endTime, end).timeIntervalSince(from) / 60)
                let startMinute = Float(from.timeIntervalSince(start) / 60)
                latestEnd = max(latestEnd, startMinute + minutes)
                return IOSGuideRow.Slot(program: Int32(index), startMinute: startMinute, minutes: minutes, latestEndMinute: latestEnd)
            }
            return slots.isEmpty ? empty : IOSGuideRow(programs: programs, slots: slots)
        }
    }

    /// Listings are ordered by start, but a long programme can outlast several later ones.
    /// Skip a prefix only when every programme in it has ended, then check each candidate.
    static func forEachVisibleIndex(in row: IOSGuideRow, from start: CGFloat, through end: CGFloat,
                                    _ visit: (Int) -> Void) {
        let spans = row.slots, start = Float(start), end = Float(end)
        var low = 0, high = spans.count
        while low < high {
            let mid = (low + high) / 2
            if spans[mid].latestEndMinute < start { low = mid + 1 } else { high = mid }
        }
        for item in low..<spans.count {
            let minute = spans[item].startMinute
            if minute > end { break }
            if minute + spans[item].minutes >= start { visit(item) }
        }
    }
}

// MARK: - Coordinator

@MainActor
final class IOSLiveGuideCoordinator: NSObject, UICollectionViewDataSource, UICollectionViewDelegate {
    private static let historyMinutes: TimeInterval = 120
    private static let maxHoursAhead = TimeInterval(LiveTVDataStore.epgMaxHoursAhead)

    fileprivate let layout = IOSLiveGuideLayout()
    lazy var collectionView: UICollectionView = makeCollectionView()
    private var guide: IOSLiveGuideView?
    private(set) var channels: [UnifiedChannel] = []
    private(set) var rows: [IOSGuideRow] = []
    private var recordingIds: Set<String> = []
    private var headings: [Int: String] = [:]
    private var lastJump = IOSGuideJump()
    private var period = GuidePeriod.now
    private var hasPositioned = false
    /// The start of the installed rows. `desiredStart` is what the next build uses.
    fileprivate private(set) var windowStart = Date()
    private var desiredStart = Date()
    /// The newest data a build has not started on, and whether one runs.
    private var wanted: IOSGuideSnapshot?
    private var isBuilding = false
    /// A jump asked for while rows are pending; it lands with them.
    private var pendingJump: (date: Date, animated: Bool)?
    private(set) var installCount = 0
    private var isPending: Bool { isBuilding || wanted != nil }

    override init() {
        super.init()
        windowStart = Self.defaultStart()
        desiredStart = windowStart
    }

    private func makeCollectionView() -> UICollectionView {
        let view = UICollectionView(frame: .zero, collectionViewLayout: layout)
        view.backgroundColor = UIColor(AppTheme.background)
        view.contentInsetAdjustmentBehavior = .never
        view.showsHorizontalScrollIndicator = false
        view.isDirectionalLockEnabled = true
        view.bouncesHorizontally = false
        view.dataSource = self
        view.delegate = self
        view.register(IOSLiveGuideProgramCell.self, forCellWithReuseIdentifier: IOSLiveGuideProgramCell.reuseID)
        for kind in IOSLiveGuideLayout.Kind.allCases {
            view.register(kind.viewClass, forSupplementaryViewOfKind: kind.rawValue, withReuseIdentifier: kind.rawValue)
        }
        layout.coordinator = self
        return view
    }

    // MARK: Data

    func update(_ guide: IOSLiveGuideView) {
        let last = self.guide
        self.guide = guide
        if last.map({ Self.showsOtherRows($0, guide) }) ?? true { rebuild() }
        if guide.jump != lastJump {
            lastJump = guide.jump
            jump(to: guide.jump.period)
        }
    }

    /// Asked at each pass of the page around it, so nothing here may walk the guide.
    private static func showsOtherRows(_ old: IOSLiveGuideView, _ new: IOSLiveGuideView) -> Bool {
        old.epgRevision != new.epgRevision || old.loadedThrough != new.loadedThrough || old.recordingIds != new.recordingIds
            || old.headings != new.headings || old.channels != new.channels
    }

    private var windowEnd: Date {
        let now = Date()
        let floor = Self.floorToHalfHour(now)
        let loaded = max(guide?.loadedThrough ?? floor, floor.addingTimeInterval(6 * 3600))
        return min(loaded, now.addingTimeInterval(Self.maxHoursAhead * 3600))
    }

    /// Programmes a build may walk and still run on the main actor: a few milliseconds.
    private static let inlineBuildLimit = 4_000

    private static func isSmall(_ guide: IOSLiveGuideView) -> Bool {
        guard guide.channels.count <= inlineBuildLimit else { return false }
        return guide.channels.reduce(0) { $0 + max(guide.epg[$1.id]?.count ?? 0, 1) } <= inlineBuildLimit
    }

    /// Rebuilds the rows. A small guide builds in place; a large one builds off
    /// the main actor, one build at a time, and the newest data wins.
    private func rebuild() {
        guard let guide else { return }
        let snapshot = IOSGuideSnapshot(channels: guide.channels, epg: guide.epg, recordingIds: guide.recordingIds,
                                        start: desiredStart, end: windowEnd, headings: guide.headings)
        if !isBuilding, Self.isSmall(guide) {
            wanted = nil
            install(IOSGuideRows.build(snapshot), for: snapshot)
        } else {
            wanted = snapshot
            startBuild()
        }
    }

    /// A result that newer data has overtaken is dropped and the newest builds
    /// next, so a burst of guide chunks costs one rebuild.
    private func startBuild() {
        guard !isBuilding, let snapshot = wanted else { return }
        wanted = nil
        isBuilding = true
        Task { [weak self] in
            let built = await Task.detached(priority: .userInitiated) { IOSGuideRows.build(snapshot) }.value
            guard let self else { return }
            isBuilding = false
            if wanted == nil { install(built, for: snapshot) } else { startBuild() }
        }
    }

    private func install(_ built: [IOSGuideRow], for snapshot: IOSGuideSnapshot) {
        installCount += 1
        channels = snapshot.channels
        recordingIds = snapshot.recordingIds
        // Freeing a big old row set takes tens of milliseconds: do it off the main actor.
        let old = rows
        Task.detached(priority: .utility) { withExtendedLifetime(old) {} }
        rows = built
        windowStart = snapshot.start
        headings = snapshot.headings
        layout.headingRows = snapshot.headings.keys.sorted()
        layout.totalMinutes = snapshot.totalMinutes
        layout.timelineStart = snapshot.start
        layout.now = Date()
        layout.invalidateLayout()
        collectionView.reloadData()
        if let jump = pendingJump {
            pendingJump = nil
            collectionView.layoutIfNeeded()
            setLeftEdge(to: jump.date, animated: jump.animated)
        }
    }

    // MARK: Time

    private static func defaultStart() -> Date {
        floorToHalfHour(Date()).addingTimeInterval(-historyMinutes * 60)
    }

    func tick() {
        layout.now = Date()
        layout.invalidateLayout()
        // Not `reconfigureItems`: it goes through every row of the guide, 130 ms on a big lineup.
        for indexPath in collectionView.indexPathsForVisibleItems {
            if let cell = collectionView.cellForItem(at: indexPath) { configure(cell, at: indexPath) }
        }
    }

    func jumpToNow(animated: Bool) {
        if Date().timeIntervalSince(desiredStart) > (Self.historyMinutes + 30) * 60 {
            desiredStart = Self.defaultStart()
            rebuild()
            collectionView.layoutIfNeeded()
        }
        // Past the half hour, a quarter of an hour of it stays: what is about to end can still be read.
        jump(to: Self.floorToHalfHour(Date().addingTimeInterval(-15 * 60)), animated: animated)
    }

    private func jump(to period: GuidePeriod) {
        self.period = period
        if let start = period.start(now: Date()) { jump(to: start, animated: true) } else { jumpToNow(animated: true) }
    }

    /// Only what a finger moved: a jump over three days would light each on its way.
    private func reportPeriod() {
        guard collectionView.isTracking || collectionView.isDecelerating else { return }
        let reached = GuidePeriod.containing(dateAtLeftEdge(), now: Date())
        guard reached != period else { return }
        period = reached
        guide?.reached(reached)
    }

    private func jump(to date: Date, animated: Bool) {
        // The rows it would move over are still being built: jump when they land.
        guard !isPending else { pendingJump = (date, animated); return }
        setLeftEdge(to: date, animated: animated)
    }

    /// Now, the coming evening, then each day the guide reaches, from its evening too: that is when people watch.
    private func dayMenu() -> [UIMenuElement] {
        GuidePeriod.all(from: Date(), through: windowEnd).map { period in
            UIAction(title: period.title()) { [weak self] _ in
                self?.jump(to: period)
                self?.guide?.reached(period)
            }
        }
    }

    /// Back after hours: the old window starts in the past, so move to Now.
    func jumpToNowIfStale() {
        guard Date().timeIntervalSince(desiredStart) > (Self.historyMinutes + 30) * 60 else { return }
        collectionView.layoutIfNeeded()
        jumpToNow(animated: false)
    }

    func containerDidLayout(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        guard !hasPositioned else { return }
        hasPositioned = true
        collectionView.layoutIfNeeded()
        jumpToNow(animated: false)
    }

    /// Dynamic Type or size class changed: new metrics, same time on the left. The container's traits:
    /// the collection view inside still has the old ones when the change is reported.
    func metricsChanged(_ traits: UITraitCollection) {
        let date = dateAtLeftEdge()
        layout.metrics = GuideMetrics(traits: traits)
        layout.invalidateLayout()
        collectionView.reloadData()
        collectionView.layoutIfNeeded()
        setLeftEdge(to: date, animated: false)
    }

    private func dateAtLeftEdge() -> Date {
        windowStart.addingTimeInterval(TimeInterval(collectionView.contentOffset.x / layout.metrics.pointsPerMinute * 60))
    }

    private func setLeftEdge(to date: Date, animated: Bool) {
        let x = CGFloat(date.timeIntervalSince(windowStart) / 60) * layout.metrics.pointsPerMinute
        let maxX = max(0, collectionView.contentSize.width - collectionView.bounds.width)
        collectionView.setContentOffset(CGPoint(x: min(max(x, 0), maxX), y: collectionView.contentOffset.y), animated: animated)
    }

    static func floorToHalfHour(_ date: Date) -> Date {
        let seconds = date.timeIntervalSinceReferenceDate
        return Date(timeIntervalSinceReferenceDate: (seconds / 1800).rounded(.down) * 1800)
    }

    // MARK: Data source

    func numberOfSections(in collectionView: UICollectionView) -> Int { rows.count }

    func collectionView(_ collectionView: UICollectionView, numberOfItemsInSection section: Int) -> Int {
        rows[section].count
    }

    fileprivate func span(at indexPath: IndexPath) -> IOSGuideSpan? {
        guard let row = rows[safe: indexPath.section], row.indices.contains(indexPath.item) else { return nil }
        return row[indexPath.item]
    }

    func collectionView(_ collectionView: UICollectionView, cellForItemAt indexPath: IndexPath) -> UICollectionViewCell {
        let cell = collectionView.dequeueReusableCell(withReuseIdentifier: IOSLiveGuideProgramCell.reuseID, for: indexPath)
        configure(cell, at: indexPath)
        return cell
    }

    private func configure(_ cell: UICollectionViewCell, at indexPath: IndexPath) {
        let program = span(at: indexPath)?.program
        (cell as? IOSLiveGuideProgramCell)?.configure(program: program, isRecording: program.map { recordingIds.contains($0.id) } ?? false)
    }

    func collectionView(_ collectionView: UICollectionView, viewForSupplementaryElementOfKind kind: String,
                        at indexPath: IndexPath) -> UICollectionReusableView {
        let view = collectionView.dequeueReusableSupplementaryView(ofKind: kind, withReuseIdentifier: kind, for: indexPath)
        switch view {
        case let view as IOSLiveGuideChannelView:
            if let channel = channels[safe: indexPath.section] {
                LiveTVDataStore.shared.channelAppeared(channel)
                view.configure(channel: channel, nowTitle: currentTitle(for: indexPath.section)) { [weak self] in
                    self?.guide?.actions.play(channel)
                }
            }
        case let view as IOSLiveGuideHeadingView:
            view.configure(title: headings[indexPath.section])
        case let view as IOSLiveGuideRulerView:
            view.configure(time: windowStart.addingTimeInterval(TimeInterval(indexPath.item * 30 * 60)))
        case let view as IOSLiveGuideCornerView:
            view.configure(date: dateAtLeftEdge())
            view.makeMenu = { [weak self] in self?.dayMenu() ?? [] }
        default:
            break
        }
        return view
    }

    private func currentTitle(for section: Int) -> String? {
        let now = Date()
        return rows[section].first { ($0.program?.startTime ?? .distantFuture) <= now && ($0.program?.endTime ?? .distantPast) > now }?
            .program?.displayTitle
    }

    // MARK: Delegate

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let channel = channels[safe: indexPath.section], let guide else { return }
        let program = span(at: indexPath)?.program
        if program?.isCurrentlyAiring ?? true {
            guide.actions.play(channel)
        } else {
            guide.actions.details(LiveProgrammeSelection(channel: channel, program: program))
        }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath],
                        point: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let channel = channels[safe: indexPath.section], let guide else { return nil }
        let program = span(at: indexPath)?.program
        return UIContextMenuConfiguration(actionProvider: { _ in guide.actions.menu(channel, program) })
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if let corner = collectionView.supplementaryView(forElementKind: IOSLiveGuideLayout.Kind.corner.rawValue,
                                                         at: IndexPath(item: 0, section: 0)) as? IOSLiveGuideCornerView {
            corner.configure(date: dateAtLeftEdge())
        }
        reportPeriod()
    }

    /// Settles on half-hour columns, like the ruler.
    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint,
                                   targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        let column = 30 * layout.metrics.pointsPerMinute
        let maxX = max(0, scrollView.contentSize.width - scrollView.bounds.width)
        targetContentOffset.pointee.x = min((targetContentOffset.pointee.x / column).rounded() * column, maxX)
    }
}

// MARK: - Container

final class IOSLiveGuideContainer: UIView {
    private let coordinator: IOSLiveGuideCoordinator
    private var timer: Timer?
    private var foregroundObserver: NSObjectProtocol?
    private var bottomInset: CGFloat = 0

    init(coordinator: IOSLiveGuideCoordinator) {
        self.coordinator = coordinator
        super.init(frame: .zero)
        backgroundColor = UIColor(AppTheme.background)
        addSubview(coordinator.collectionView)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self, UITraitHorizontalSizeClass.self]) {
            (self: IOSLiveGuideContainer, _: UITraitCollection) in
            self.coordinator.metricsChanged(self.traitCollection)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        coordinator.collectionView.frame = bounds
        adoptTabBar()
        coordinator.containerDidLayout(bounds.size)
    }

    /// The now line and past programmes move with the clock, only while on screen.
    override func didMoveToWindow() {
        super.didMoveToWindow()
        timer?.invalidate()
        timer = nil
        foregroundObserver.map(NotificationCenter.default.removeObserver)
        foregroundObserver = nil
        guard window != nil else { return }
        coordinator.metricsChanged(traitCollection)
        coordinator.jumpToNowIfStale()
        foregroundObserver = NotificationCenter.default.addObserver(
            forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.coordinator.jumpToNowIfStale() }
        }
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.coordinator.tick() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Scrolls under the floating tab bar and lets it minimize on scroll. With no tab bar
    /// (the iPad sidebar) the last row still clears the home indicator. Recomputed on every
    /// layout, so the inset follows the tab bar as a window narrows into one and widens out.
    private func adoptTabBar() {
        var responder: UIResponder? = self
        var tabBar: UITabBar?
        while let current = responder {
            if let controller = current as? UIViewController {
                controller.setContentScrollView(coordinator.collectionView, for: .bottom)
                tabBar = tabBar ?? controller.tabBarController?.tabBar
            }
            responder = current.next
        }
        var overlap = safeAreaInsets.bottom
        if let tabBar, !tabBar.isHidden {
            overlap = max(overlap, bounds.maxY - tabBar.convert(tabBar.bounds, to: self).minY)
        }
        guard abs(overlap - bottomInset) > 0.5 else { return }
        bottomInset = overlap
        coordinator.collectionView.contentInset.bottom = overlap
        coordinator.collectionView.verticalScrollIndicatorInsets.bottom = overlap
    }
}

// MARK: - Layout

private final class IOSLiveGuideAttributes: UICollectionViewLayoutAttributes {
    /// How far the cell runs under the channel column, so its text can stay visible.
    var hiddenLeading: CGFloat = 0
    var isPast = false

    override func copy(with zone: NSZone? = nil) -> Any {
        let copy = super.copy(with: zone) as! IOSLiveGuideAttributes
        copy.hiddenLeading = hiddenLeading
        copy.isPast = isPast
        return copy
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let other = object as? IOSLiveGuideAttributes else { return false }
        return super.isEqual(object) && hiddenLeading == other.hiddenLeading && isPast == other.isPast
    }
}

/// Content x runs from the channel column's right edge; y from below the ruler.
private final class IOSLiveGuideLayout: UICollectionViewLayout {
    enum Kind: String, CaseIterable {
        case channel = "guide-channel"
        case heading = "guide-heading"
        case ruler = "guide-ruler"
        case corner = "guide-corner"
        case now = "guide-now"

        var viewClass: AnyClass {
            switch self {
            case .channel: return IOSLiveGuideChannelView.self
            case .heading: return IOSLiveGuideHeadingView.self
            case .ruler: return IOSLiveGuideRulerView.self
            case .corner: return IOSLiveGuideCornerView.self
            case .now: return IOSLiveGuideNowView.self
            }
        }
    }

    weak var coordinator: IOSLiveGuideCoordinator?
    var metrics = GuideMetrics(traits: .current)
    var totalMinutes: CGFloat = 0
    /// The rows with a heading above them, in order.
    var headingRows: [Int] = []
    var timelineStart = Date()
    var now = Date()

    override class var layoutAttributesClass: AnyClass { IOSLiveGuideAttributes.self }

    private var rowCount: Int { coordinator?.rows.count ?? 0 }

    override var collectionViewContentSize: CGSize {
        CGSize(width: metrics.channelWidth + totalMinutes * metrics.pointsPerMinute,
               height: rowTop(rowCount))
    }

    private func rowTop(_ row: Int) -> CGFloat {
        let headingsAbove = headingRows.prefix { $0 <= row }.count
        return metrics.rulerHeight + CGFloat(row) * metrics.rowHeight + CGFloat(headingsAbove) * metrics.headingHeight
    }

    override func shouldInvalidateLayout(forBoundsChange newBounds: CGRect) -> Bool { true }

    private var offset: CGPoint { collectionView?.contentOffset ?? .zero }

    private func minuteX(_ minute: CGFloat) -> CGFloat { metrics.channelWidth + minute * metrics.pointsPerMinute }

    override func layoutAttributesForItem(at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard let span = coordinator?.span(at: indexPath) else { return nil }
        let gap = metrics.gap
        let attributes = IOSLiveGuideAttributes(forCellWith: indexPath)
        attributes.frame = CGRect(
            x: minuteX(span.startMinute) + gap / 2,
            y: rowTop(indexPath.section) + gap / 2,
            width: max(2, span.minutes * metrics.pointsPerMinute - gap),
            height: metrics.rowHeight - gap
        )
        attributes.hiddenLeading = max(0, offset.x + metrics.channelWidth - attributes.frame.minX)
        attributes.isPast = (span.program?.endTime ?? .distantFuture) <= now
        return attributes
    }

    override func layoutAttributesForSupplementaryView(ofKind elementKind: String,
                                                       at indexPath: IndexPath) -> UICollectionViewLayoutAttributes? {
        guard let kind = Kind(rawValue: elementKind), let collectionView else { return nil }
        let attributes = IOSLiveGuideAttributes(forSupplementaryViewOfKind: elementKind, with: indexPath)
        switch kind {
        case .channel:
            attributes.frame = CGRect(x: offset.x, y: rowTop(indexPath.section),
                                      width: metrics.channelWidth, height: metrics.rowHeight)
            attributes.zIndex = 10
        case .heading:
            attributes.frame = CGRect(x: offset.x, y: rowTop(indexPath.section) - metrics.headingHeight,
                                      width: collectionView.bounds.width, height: metrics.headingHeight)
            attributes.zIndex = 11
        case .ruler:
            let column = 30 * metrics.pointsPerMinute
            attributes.frame = CGRect(x: metrics.channelWidth + CGFloat(indexPath.item) * column, y: offset.y,
                                      width: column, height: metrics.rulerHeight)
            attributes.zIndex = 12
        case .corner:
            attributes.frame = CGRect(x: offset.x, y: offset.y, width: metrics.channelWidth, height: metrics.rulerHeight)
            attributes.zIndex = 20
        case .now:
            let x = minuteX(CGFloat(now.timeIntervalSince(timelineStart) / 60))
            attributes.frame = CGRect(x: x - 5, y: offset.y + metrics.rulerHeight - 5,
                                      width: 10, height: collectionView.bounds.height - metrics.rulerHeight + 5)
            attributes.zIndex = 13
            attributes.isHidden = x < offset.x + metrics.channelWidth
        }
        return attributes
    }

    override func layoutAttributesForElements(in rect: CGRect) -> [UICollectionViewLayoutAttributes]? {
        guard let coordinator, rowCount > 0 else { return [] }
        var result: [UICollectionViewLayoutAttributes] = []
        // As if every heading were above: a few rows early at most, never late.
        let headingsHeight = CGFloat(headingRows.count) * metrics.headingHeight
        let first = max(0, Int(((rect.minY - metrics.rulerHeight - headingsHeight) / metrics.rowHeight).rounded(.down)))
        let last = min(rowCount - 1, Int(((rect.maxY - metrics.rulerHeight) / metrics.rowHeight).rounded(.down)))
        if first <= last {
            let start = (rect.minX - metrics.channelWidth) / metrics.pointsPerMinute
            let end = (rect.maxX - metrics.channelWidth) / metrics.pointsPerMinute
            for section in first...last {
                IOSGuideRows.forEachVisibleIndex(in: coordinator.rows[section], from: start, through: end) { item in
                    if let cell = layoutAttributesForItem(at: IndexPath(item: item, section: section)) { result.append(cell) }
                }
                if let channel = layoutAttributesForSupplementaryView(ofKind: Kind.channel.rawValue,
                                                                      at: IndexPath(item: 0, section: section)) {
                    result.append(channel)
                }
            }
        }
        for row in headingRows {
            if let heading = layoutAttributesForSupplementaryView(ofKind: Kind.heading.rawValue, at: IndexPath(item: 0, section: row)),
               heading.frame.intersects(rect) {
                result.append(heading)
            }
        }
        // Only the ruler columns in view, never one per half hour of the whole window.
        let column = 30 * metrics.pointsPerMinute
        let columns = Int((totalMinutes / 30).rounded(.up))
        let firstColumn = max(0, Int(((rect.minX - metrics.channelWidth) / column).rounded(.down)))
        let lastColumn = min(columns - 1, Int(((rect.maxX - metrics.channelWidth) / column).rounded(.down)))
        if firstColumn <= lastColumn {
            for column in firstColumn...lastColumn {
                if let ruler = layoutAttributesForSupplementaryView(ofKind: Kind.ruler.rawValue,
                                                                    at: IndexPath(item: column, section: 0)) {
                    result.append(ruler)
                }
            }
        }
        for kind in [Kind.corner, .now] {
            if let view = layoutAttributesForSupplementaryView(ofKind: kind.rawValue, at: IndexPath(item: 0, section: 0)) {
                result.append(view)
            }
        }
        return result
    }
}

// MARK: - Views

private final class IOSLiveGuideProgramCell: UICollectionViewCell {
    static let reuseID = "guide-program"
    private static let textInset: CGFloat = 11

    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let summaryLabel = UILabel()
    private let stack = UIStackView()
    /// How much of the airing has gone by, along the bottom edge.
    private let track = UIView()
    private let elapsedView = UIView()
    private let recordingDot = UIView()
    private var textLeading: NSLayoutConstraint!
    private var program: UnifiedProgram?
    private var isRecording = false
    private var isPast = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        contentView.layer.cornerRadius = 8
        contentView.layer.cornerCurve = .continuous
        contentView.clipsToBounds = true
        track.backgroundColor = UIColor(AppTheme.progressTrack)
        elapsedView.backgroundColor = UIColor(AppTheme.progress)
        contentView.addSubview(track)
        track.addSubview(elapsedView)

        titleLabel.font = GuideFonts.font(.footnote, size: 13, weight: .semibold)
        subtitleLabel.font = GuideFonts.font(.caption1, size: 11.5, weight: .regular)
        subtitleLabel.textColor = UIColor(AppTheme.secondaryText)
        summaryLabel.font = GuideFonts.font(.caption1, size: 11.5, weight: .regular)
        summaryLabel.textColor = UIColor(AppTheme.secondaryText)
        for label in [titleLabel, subtitleLabel, summaryLabel] {
            label.adjustsFontForContentSizeCategory = true
            label.lineBreakMode = .byTruncatingTail
        }
        for label in [titleLabel, subtitleLabel, summaryLabel] { stack.addArrangedSubview(label) }
        stack.axis = .vertical
        stack.spacing = 1
        stack.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(stack)

        recordingDot.backgroundColor = UIColor(AppTheme.progress)
        recordingDot.layer.cornerRadius = 3.5
        recordingDot.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(recordingDot)

        textLeading = stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: Self.textInset)
        NSLayoutConstraint.activate([
            textLeading,
            stack.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -12),
            stack.centerYAnchor.constraint(equalTo: contentView.centerYAnchor),
            recordingDot.widthAnchor.constraint(equalToConstant: 7),
            recordingDot.heightAnchor.constraint(equalToConstant: 7),
            recordingDot.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 6),
            recordingDot.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -6),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
        hoverStyle = UIHoverStyle(effect: .highlight, shape: .rect(cornerRadius: 8))
        updateColors()
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(program: UnifiedProgram?, isRecording: Bool) {
        self.program = program
        self.isRecording = isRecording
        titleLabel.text = program?.displayTitle ?? String(localized: "No guide data")
        let time = program?.startTime.formatted(.dateTime.hour().minute())
        let subtitle = [time, program?.guideTag, program?.guideDetail].compactMap { $0 }.joined(separator: " · ")
        subtitleLabel.text = subtitle.isEmpty ? nil : subtitle
        subtitleLabel.isHidden = subtitle.isEmpty
        recordingDot.isHidden = !isRecording
        summaryLabel.text = program?.description
        setNeedsLayout()

        let airing = program?.isCurrentlyAiring ?? true
        accessibilityLabel = titleLabel.text
        var value = program.map { [$0.timeRange] } ?? []
        if program?.isCurrentlyAiring == true { value.append(String(localized: "On now")) }
        if isRecording { value.append(String(localized: "Recording")) }
        accessibilityValue = value.joined(separator: ", ")
        accessibilityHint = airing ? String(localized: "Plays the channel") : String(localized: "Shows details")
    }

    override func apply(_ layoutAttributes: UICollectionViewLayoutAttributes) {
        super.apply(layoutAttributes)
        guard let attributes = layoutAttributes as? IOSLiveGuideAttributes else { return }
        textLeading.constant = Self.textInset + min(attributes.hiddenLeading, max(0, bounds.width - 40))
        // Half an hour is narrow on a phone, so a title may take two lines; in less than that, they would cut its words.
        let room = attributes.size.width - textLeading.constant - 12
        titleLabel.numberOfLines = room < 58 ? 1 : 2
        // An end of programme too short for a word.
        stack.isHidden = room < 30
        if attributes.isPast != isPast {
            isPast = attributes.isPast
            updateColors()
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        track.isHidden = program?.isCurrentlyAiring != true
        track.frame = CGRect(x: 0, y: bounds.height - 3, width: bounds.width, height: 3)
        elapsedView.frame = CGRect(x: 0, y: 0, width: bounds.width * (program?.currentProgress ?? 0), height: 3)
        // A third line only where it does not crowd the first two.
        summaryLabel.isHidden = program?.description?.isEmpty != false || bounds.height < 78 || bounds.width < 150
    }

    override var isHighlighted: Bool { didSet { updateColors() } }

    private func updateColors() {
        contentView.backgroundColor = isHighlighted
            ? UIColor(AppTheme.raisedSurface)
            : (isPast ? UIColor(AppTheme.surface).withAlphaComponent(0.45) : UIColor(AppTheme.surface))
        titleLabel.textColor = UIColor(isPast ? AppTheme.secondaryText : AppTheme.text)
    }
}

private final class IOSLiveGuideChannelView: UICollectionReusableView {
    private let box = UIView()
    /// White, as on the other pages: many logos are black.
    private let plate = UIView()
    private let logoView = UIImageView()
    private let nameLabel = UILabel()
    private let numberLabel = UILabel()
    private var logoTask: Task<Void, Never>?
    private var onTap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(AppTheme.background)
        box.backgroundColor = UIColor(AppTheme.surface)
        box.layer.cornerRadius = 8
        box.layer.cornerCurve = .continuous
        box.translatesAutoresizingMaskIntoConstraints = false
        addSubview(box)

        plate.backgroundColor = .white
        plate.layer.cornerRadius = 6
        plate.layer.cornerCurve = .continuous
        logoView.contentMode = .scaleAspectFit
        logoView.translatesAutoresizingMaskIntoConstraints = false
        plate.addSubview(logoView)
        nameLabel.font = GuideFonts.font(.caption1, size: 11.5, weight: .semibold)
        nameLabel.textAlignment = .center
        nameLabel.textColor = UIColor(AppTheme.text)
        nameLabel.adjustsFontSizeToFitWidth = true
        nameLabel.minimumScaleFactor = 0.8
        numberLabel.font = GuideFonts.font(.caption2, size: 10.5, weight: .medium)
        numberLabel.textColor = UIColor(AppTheme.secondaryText)
        numberLabel.textAlignment = .center
        for label in [nameLabel, numberLabel] { label.adjustsFontForContentSizeCategory = true }

        let stack = UIStackView(arrangedSubviews: [plate, nameLabel, numberLabel])
        stack.axis = .vertical
        stack.spacing = 2
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        box.addSubview(stack)

        NSLayoutConstraint.activate([
            box.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            box.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -3),
            box.topAnchor.constraint(equalTo: topAnchor, constant: 1.5),
            box.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -1.5),
            stack.leadingAnchor.constraint(equalTo: box.leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(equalTo: box.trailingAnchor, constant: -6),
            stack.centerYAnchor.constraint(equalTo: box.centerYAnchor),
            stack.topAnchor.constraint(greaterThanOrEqualTo: box.topAnchor, constant: 4),
            plate.heightAnchor.constraint(equalTo: box.heightAnchor, multiplier: 0.44),
            plate.widthAnchor.constraint(equalTo: plate.heightAnchor, multiplier: 1.7),
            plate.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor),
            logoView.topAnchor.constraint(equalTo: plate.topAnchor, constant: 2),
            logoView.bottomAnchor.constraint(equalTo: plate.bottomAnchor, constant: -2),
            logoView.leadingAnchor.constraint(equalTo: plate.leadingAnchor, constant: 4),
            logoView.trailingAnchor.constraint(equalTo: plate.trailingAnchor, constant: -4),
        ])

        addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityHint = String(localized: "Plays the channel")
        box.hoverStyle = UIHoverStyle(effect: .highlight, shape: .rect(cornerRadius: 8))
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(channel: UnifiedChannel, nowTitle: String?, onTap: @escaping () -> Void) {
        self.onTap = onTap
        // The country and quality marks left no room to tell France 2 from France 3. Quality has its own line.
        nameLabel.text = channel.plainName
        let details = [channel.channelNumber.map(String.init), ChannelName(channel.providerName).quality?.label].compactMap { $0 }
        numberLabel.text = details.joined(separator: " · ")
        numberLabel.isHidden = details.isEmpty
        accessibilityLabel = channel.numberAndName
        accessibilityValue = nowTitle

        logoTask?.cancel()
        let cached = channel.logoURL.flatMap { IOSArtworkCache.shared.cachedImage(for: $0) }
        show(logo: cached)
        guard cached == nil, let url = channel.logoURL else { return }
        logoTask = Task { [weak self] in
            let image = await IOSArtworkCache.shared.image(for: url)
            guard !Task.isCancelled else { return }
            self?.show(logo: image)
        }
    }

    private func show(logo: UIImage?) {
        logoView.image = logo
        plate.isHidden = logo == nil
        // Sky Sport channels differ by their last word: without a logo the name takes its room.
        nameLabel.numberOfLines = logo != nil ? 1 : numberLabel.isHidden ? 3 : 2
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        logoTask?.cancel()
        show(logo: nil)
    }

    @objc private func tapped() { onTap?() }

    override func accessibilityActivate() -> Bool {
        onTap?()
        return true
    }
}

/// The name of a list or folder, above its first channel.
private final class IOSLiveGuideHeadingView: UICollectionReusableView {
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(AppTheme.background)
        label.font = GuideFonts.font(.headline, size: 17, weight: .bold)
        label.adjustsFontForContentSizeCategory = true
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            label.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .header
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(title: String?) {
        label.text = title
        accessibilityLabel = title
    }
}

private final class IOSLiveGuideRulerView: UICollectionReusableView {
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(AppTheme.background)
        label.font = GuideFonts.font(.footnote, size: 12, weight: .semibold)
        label.textColor = .secondaryLabel
        label.adjustsFontForContentSizeCategory = true
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        let tick = UIView()
        tick.backgroundColor = .separator
        tick.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tick)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 6),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            tick.leadingAnchor.constraint(equalTo: leadingAnchor),
            tick.widthAnchor.constraint(equalToConstant: 1),
            tick.heightAnchor.constraint(equalTo: heightAnchor, multiplier: 0.4),
            tick.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        isAccessibilityElement = false
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(time: Date) {
        label.text = time.formatted(.dateTime.hour().minute())
    }
}

/// The day shown at the left edge. A tap offers the others.
private final class IOSLiveGuideCornerView: UICollectionReusableView {
    var makeMenu: () -> [UIMenuElement] = { [] }
    private let button = UIButton(configuration: .plain())

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(AppTheme.background)
        button.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 2, bottom: 0, trailing: 2)
        button.configuration?.image = UIImage(systemName: "chevron.down", withConfiguration: UIImage.SymbolConfiguration(pointSize: 7, weight: .bold))
        button.configuration?.imagePlacement = .bottom
        button.configuration?.imagePadding = 1
        button.configuration?.baseForegroundColor = .label
        button.configuration?.titleLineBreakMode = .byTruncatingTail
        button.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { attributes in
            var attributes = attributes
            attributes.font = GuideFonts.font(.footnote, size: 12, weight: .bold)
            return attributes
        }
        // Built at each opening: the days change with the clock and with what has loaded.
        button.menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] show in show(self?.makeMenu() ?? []) }])
        button.showsMenuAsPrimaryAction = true
        button.accessibilityHint = String(localized: "Goes to another day")
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)
        NSLayoutConstraint.activate([
            button.leadingAnchor.constraint(equalTo: leadingAnchor),
            button.trailingAnchor.constraint(equalTo: trailingAnchor),
            button.topAnchor.constraint(equalTo: topAnchor),
            button.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    func configure(date: Date) {
        let title = Calendar.current.isDateInToday(date) ? String(localized: "Today") : date.formatted(.dateTime.weekday(.abbreviated).day())
        // Called on every scroll step.
        if button.configuration?.title != title { button.configuration?.title = title }
    }
}

/// The current time: a red line with a dot where it meets the ruler.
private final class IOSLiveGuideNowView: UICollectionReusableView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        let dot = UIView(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
        dot.backgroundColor = UIColor(AppTheme.progress)
        dot.layer.cornerRadius = 5
        let line = UIView()
        // It runs over the titles.
        line.backgroundColor = UIColor(AppTheme.progress).withAlphaComponent(0.5)
        addSubview(line)
        addSubview(dot)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func apply(_ layoutAttributes: UICollectionViewLayoutAttributes) {
        super.apply(layoutAttributes)
        subviews.first?.frame = CGRect(x: 4, y: 5, width: 2, height: max(0, layoutAttributes.size.height - 5))
    }
}
