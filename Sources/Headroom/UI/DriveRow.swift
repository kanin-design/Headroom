import SwiftUI

/// The bottom row: the disk the map is of at the left, the folder you're in right after it, and in Backup, where its files
/// go at the right. Its height is kept free in every view, so nothing moves when the right capsule appears.
struct DriveRow: View {
    let model: AppModel

    /// How tall the row is, which the ring and its names keep clear of.
    static let height: CGFloat = 34

    var body: some View {
        HStack(spacing: 0) {
            SourceCapsule(model: model)
            // Where you are, right after the disk it's on, and the way to what's pointed at: in a view tree of its own, as
            // it changes with the pointer.
            PathIsland(model: model)
                .frame(maxWidth: .infinity)
                .padding(.leading, 6)
                .padding(.trailing, 12)
            if model.mode == .backup {
                DestinationCapsule(model: model)
                    .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .trailing)))
            }
        }
        .frame(height: Self.height)
        .padding(.horizontal, 16)
        .animation(.easeOut(duration: 0.18), value: model.mode == .backup)
    }
}

/// One drive in a capsule of glass: its icon, its name, and how much is free on it.
private struct DriveCapsuleLabel: View {
    let icon: String
    let title: String
    let detail: String
    var dim = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(Kit.Font.headline.weight(.medium))
                .foregroundStyle(.white.opacity(dim ? 0.45 : 0.8))
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(Kit.Font.strong)
                    .foregroundStyle(.white.opacity(dim ? 0.55 : 0.95))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(detail)
                    .font(Kit.Font.detail.monospacedDigit())
                    .foregroundStyle(Kit.Text.tertiary)
                    .lineLimit(1)
            }
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(.white.opacity(0.4))
        }
        .padding(.leading, 12)
        .padding(.trailing, 10)
        .frame(height: DriveRow.height)
        .frame(maxWidth: 260, alignment: .leading)
        .contentShape(Capsule())
        .glassEffect(.regular.interactive(), in: Capsule())
    }
}

private func icon(_ drive: DriveInfo) -> String {
    if drive.isNetwork { return "externaldrive.connected.to.line.below" }
    return drive.isBoot || drive.isInternal ? "internaldrive" : "externaldrive"
}

private func detail(_ drive: DriveInfo) -> String {
    guard drive.isConnected else { return UIText.Drives.menuDiskNotConnected(drive.fileSystemTitle) }
    return UIText.Drives.menuDisk(formatBytes(drive.free), formatBytes(drive.capacity), drive.fileSystemTitle)
}

/// The disk the map is of. Choosing another reads that one.
private struct SourceCapsule: View {
    let model: AppModel

    var body: some View {
        let current = model.volume
        let drive = model.sourceDrive
        Menu {
            ForEach(model.volumes, id: \.mountPath) { volume in
                let info = model.drives.first { $0.mountPath == volume.mountPath }
                Button {
                    model.switchVolume(volume)
                } label: {
                    Label {
                        Text(volume.shownName)
                        Text(info.map(detail) ?? UIText.Drives.diskFreeOf(formatBytes(volume.free), formatBytes(volume.capacity)))
                    } icon: {
                        Image(systemName: volume.mountPath == current?.mountPath ? "checkmark" : (volume.isBoot ? "internaldrive" : "externaldrive"))
                    }
                }
                .disabled(model.isCleaning)
            }
        } label: {
            // What's free as the map counts it, so the capsule and the middle of the ring say the same. While the disk is
            // being read, how far that's got.
            let free = model.shownFree ?? drive?.free ?? current?.free ?? 0
            let scanning = model.scanFiles > 0 ? UIText.Drives.scanning(files: formatCount(model.scanFiles)) : UIText.Drives.scanning
            DriveCapsuleLabel(
                icon: current?.isBoot == false ? "externaldrive" : "internaldrive",
                title: current?.shownName ?? UIText.Shared.disk,
                detail: model.isScanning
                    ? scanning
                    : drive.map { UIText.Drives.diskFree(formatBytes(free), $0.fileSystemTitle) }
                        ?? (current == nil ? "" : UIText.Drives.diskFree(formatBytes(free))))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(UIText.Drives.chooseDiskHelp)
        .accessibilityLabel(UIText.Drives.diskShownLabel)
    }
}

/// Where Backup's files go: the locations used before, then the other drives connected now, or any folder at all, a
/// server's share included.
private struct DestinationCapsule: View {
    let model: AppModel

    var body: some View {
        let destination = model.backup.destination
        let connected = destination.flatMap { model.connected($0.drive) }
        let used = model.usedLocations
        Menu {
            ForEach(used) { place in
                choice(place.title, on: place.drive, isCurrent: destination?.isSame(as: place) == true) {
                    model.chooseDestination(place.drive, folder: place.folder)
                }
            }
            if !used.isEmpty { Divider() }
            ForEach(model.otherDrives) { drive in
                choice(drive.name, on: drive, isCurrent: false) { model.chooseDestination(drive) }
            }
            Divider()
            Button(UIText.Drives.chooseFolder) { model.chooseDestinationFolder() }
                .disabled(model.isCleaning)
        } label: {
            if let destination {
                DriveCapsuleLabel(
                    icon: icon(destination.drive), title: destination.title,
                    detail: connected.map { UIText.Drives.diskFree(formatBytes($0.free), $0.fileSystemTitle) } ?? UIText.Shared.notConnected,
                    dim: connected == nil)
            } else {
                DriveCapsuleLabel(
                    icon: "externaldrive.badge.plus", title: UIText.Drives.chooseLocation, detail: UIText.Drives.backupLocation, dim: true)
            }
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(UIText.Drives.chooseLocationHelp)
        .accessibilityLabel(UIText.Drives.backupLocation)
    }

    /// One place to choose: its name, how full its drive is, and why it can't be chosen when it can't.
    private func choice(_ title: String, on drive: DriveInfo, isCurrent: Bool, choose: @escaping () -> Void) -> some View {
        let why = model.whyNotDestination(drive)
        return Button(action: choose) {
            Label {
                Text(title)
                Text(
                    why.map { UIText.Drives.cantChoose($0, drive.fileSystemTitle) }
                        ?? (drive.largestFile != nil ? UIText.Drives.noFilesOver4GB(detail(drive)) : detail(drive)))
            } icon: {
                Image(systemName: isCurrent ? "checkmark" : icon(drive))
            }
        }
        .disabled(why != nil || model.isCleaning)
    }
}
