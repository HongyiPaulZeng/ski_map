import Foundation
import CoreLocation
import SkiMapCore

/// CoreLocation 实现（真机）；导航态配置见详细设计 §4.6
final class LocationService: NSObject, LocationStreaming, CLLocationManagerDelegate {

    let stream: AsyncStream<LocationFix>
    private var continuation: AsyncStream<LocationFix>.Continuation?
    private let manager = CLLocationManager()

    override init() {
        var c: AsyncStream<LocationFix>.Continuation?
        self.stream = AsyncStream { c = $0 }
        self.continuation = c
        super.init()
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.activityType = .otherNavigation
        manager.distanceFilter = 5
        manager.pausesLocationUpdatesAutomatically = false
    }

    func start() {
        manager.requestWhenInUseAuthorization()
        if manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted {
            continuation?.finish()
            return
        }
        manager.allowsBackgroundLocationUpdates = false // 前台验证阶段；后台在 I7 开启（需 info.plist location 模式配合）
        manager.startUpdatingLocation()
    }

    func stop() {
        manager.stopUpdatingLocation()
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        for l in locations {
            let f = LocationFix(lat: l.coordinate.latitude,
                                lon: l.coordinate.longitude,
                                alt: l.altitude,
                                speed: max(0, l.speed),
                                course: l.speed >= 1.0 ? l.course : nil,
                                t: l.timestamp.timeIntervalSince1970,
                                acc: l.horizontalAccuracy)
            continuation?.yield(f)
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // 权限拒绝等：静默（UI 层提示）
    }
}
