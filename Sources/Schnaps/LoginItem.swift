import Combine
import Foundation
import ServiceManagement

@MainActor
protocol LoginService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginService {}

@MainActor
final class LoginItem: ObservableObject {
    private let service: any LoginService
    @Published private(set) var status: SMAppService.Status
    @Published var error: String?
    var enabled: Bool { status == .enabled }
    var needsApproval: Bool { status == .requiresApproval }

    init(service: any LoginService = SMAppService.mainApp) {
        self.service = service
        status = service.status
    }

    func refresh() { status = service.status }

    func setEnabled(_ value: Bool) {
        error = nil
        defer { refresh() }
        do {
            if value { try service.register() } else { try service.unregister() }
        } catch {
            self.error = error.localizedDescription
        }
    }
}
