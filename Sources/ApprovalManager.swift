import Foundation
import LocalAuthentication

// MARK: - Approval rules

/// 必须经过用户确认的操作类型。Agent 不能自己批准自己的申请。
enum SensitiveAction: String, CaseIterable {
    case sendMessage = "发送消息"
    case deleteContent = "删除内容"
    case purchase = "购买商品"
    case payment = "支付和转账"
    case publish = "发布内容"
    case changeSettings = "修改重要系统设置"
    case accessSensitive = "访问敏感信息"

    var risk: ApprovalRequest.Risk {
        switch self {
        case .payment, .purchase:
            return .high
        case .sendMessage, .deleteContent, .publish, .changeSettings, .accessSensitive:
            return .medium
        }
    }
}

// MARK: - Approval manager (independent module)

/// 独立审批模块：审批状态只由它控制，Agent 只能请求、不能批准。
/// 审批只能由用户在 UI 上点允许/拒绝；可选 Face ID / 密码二次确认（失败则降级为普通确认）。
@MainActor
final class ApprovalManager: ObservableObject {
    @Published var pending: [ApprovalRequest] = []
    @Published var history: [ApprovalRequest] = []

    /// 是否要求高风险操作做 Face ID / 密码二次确认。
    var requireBiometricsForHighRisk = true

    /// 请求一次审批，挂起直到用户在 UI 上决定。返回 true = 允许。
    func requestApproval(action: String, risk: ApprovalRequest.Risk, taskID: UUID? = nil) async -> Bool {
        var request = ApprovalRequest(actionDescription: action, risk: risk)
        request.taskID = taskID
        pending.append(request)
        // 等用户决定（UI 上点允许/拒绝）
        while pending.contains(where: { $0.id == request.id }) {
            try? await Task.sleep(nanoseconds: 200_000_000)
            if Task.isCancelled { return false }
        }
        // 从 history 里找最终状态
        if let settled = history.first(where: { $0.id == request.id }) {
            return settled.state == .approved
        }
        return false
    }

    /// 用户在 UI 上点允许。可选：高风险先过 Face ID / 密码。
    func approve(_ id: UUID) async {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        var request = pending[index]
        if requireBiometricsForHighRisk && request.risk == .high {
            let ok = await authenticateUser(reason: "确认执行：\(request.actionDescription)")
            guard ok else { return }
        }
        request.state = .approved
        pending.remove(at: index)
        history.insert(request, at: 0)
    }

    /// 用户在 UI 上点拒绝。
    func deny(_ id: UUID) {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return }
        var request = pending[index]
        request.state = .denied
        pending.remove(at: index)
        history.insert(request, at: 0)
    }

    /// Face ID / 设备密码二次确认。失败返回 false（不自动降级为允许）。
    private func authenticateUser(reason: String) async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // 设备不支持生物识别/密码：降级为普通确认（仍需用户在 UI 上点允许）
            return true
        }
        do {
            return try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
        } catch {
            return false
        }
    }
}
