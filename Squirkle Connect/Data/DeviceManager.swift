// Made by Lumaa

import Foundation
import WidgetKit

class DeviceManager: ObservableObject {
    static let shared: DeviceManager = .init()

    @Published private(set) public var devices: [Device] = []
    @Published public var connectionInfo: ConnectionInfo?

    init(devices: [Device]) {
        self.devices = devices
    }

    init() {
        self.devices = self.loadDevices()
    }

    func add(_ device: Device) {
        DispatchQueue.main.async {
            self.devices.append(device)
            self.saveDevices()
        }
    }

    func set(_ device: Device, at: Int) {
        DispatchQueue.main.async {
            self.devices[at] = device
            self.saveDevices()
        }
    }

    func remove(_ device: Device) {
        DispatchQueue.main.async {
            self.devices.removeAll { $0.id == device.id }
            self.saveDevices()
        }
    }

    func clear() {
        DispatchQueue.main.async {
            self.devices.removeAll()
            self.saveDevices()
        }
    }

    func checkDeviceActivity(_ device: Device) async {
        await MainActor.run {
            // Publishing redraws every view of the device, so only do it when needed
            if device.client == nil { device.client = CiderClient(device: device) }
            device.isRefreshing = true
        }

        defer {
            Task { @MainActor in
                device.isRefreshing = false
            }
        }

		let v2: Bool = CiderClient(device: device).useV2
		let url: URL? = v2 ? URL(string: "\(device.fullAddress)/api/v2/client/info") : URL(string: "\(device.fullAddress)/api/v1/playback/active")
		guard let url else { debugLog("[DeviceManager+checkDeviceActivity] Couldn't fetch device version and/or API path (\(device.friendlyName)"); return }

        var request = URLRequest(url: url)
        request.addValue(device.token, forHTTPHeaderField: "apptoken")
        Network.applyHostOverride(&request)
        request.timeoutInterval = 8

        let started = Date()
        var activity: (Data, URLResponse)?
        do {
            activity = try await Network.apiSession.data(for: request)
        } catch {
            RequestLog.record(method: "GET", url: url.absoluteString, status: nil, started: started, detail: "Activity check: \(RequestLog.describe(error))")
        }

        if let activity,
           let httpurl: HTTPURLResponse = activity.1 as? HTTPURLResponse {
            RequestLog.record(method: "GET", url: url.absoluteString, status: httpurl.statusCode, started: started, detail: "Activity check: \(RequestLog.snippet(activity.0))")
            await MainActor.run {
                let online = httpurl.statusCode == 200
                if device.isActive != online { device.isActive = online }
            }
        } else {
            await MainActor.run {
                if device.isActive { device.isActive = false }
            }
        }
    }

    private func saveDevices() {
        if let encodedDevices = try? JSONEncoder().encode(devices) {
            UserDefaults.standard.set(encodedDevices, forKey: "savedDevices")
            UserDefaults.main.set(encodedDevices, forKey: "savedDevices")
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    private func loadDevices() -> [Device] {
        guard let savedDevicesData: Data = UserDefaults.standard.data(forKey: "savedDevices") else { return [] }

        do {
            let decoder = JSONDecoder()
            let decodedDevices: [Device] = try decoder.decode([Device].self, from: savedDevicesData)
            return decodedDevices
        } catch {
            debugLog("Error decoding saved devices: \(error)")
            UserDefaults.standard.set(nil, forKey: "savedDevices") // remove devices to avoid corruption
            return []
        }
    }
}
