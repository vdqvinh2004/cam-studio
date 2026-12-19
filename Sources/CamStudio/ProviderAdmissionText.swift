import StudioProviders

extension ProviderAdmissionCheck {
    var blockedReason: ProviderAdmissionBlock? {
        if case .blocked(let block) = self { return block }
        return nil
    }
}

extension ProviderFailure {
    var isOwnershipBlocked: Bool {
        self == .unknownCompletion || self == .ownershipUncertain
    }
}

func providerAdmissionMessage(_ block: ProviderAdmissionBlock) -> String {
    switch block {
    case .staleRecord:
        studioText("The previous provider request can be cleared. Select Check for Stuck Request to confirm.")
    case .liveProcess:
        studioText("A provider process from the previous request is still running. Requests remain blocked.")
    case .processIdentityMismatch:
        studioText("The old process identifier now belongs to a different process, so ownership cannot be cleared. Requests remain blocked.")
    case .processUnverified:
        studioText("CamStudio could not verify that the previous process group has stopped. Requests remain blocked.")
    case .legacyState:
        studioText("The saved request state uses an older format. Check for Stuck Request to verify the old process has stopped.")
    case .unreadableState:
        studioText("The saved request state cannot be read. Check for Stuck Request to verify the old process has stopped.")
    case .restartRequired:
        studioText("CamStudio could not identify the previous process. Restart your Mac, then select Check for Stuck Request again.")
    case .cleanupFailed:
        studioText("The old request has stopped, but its scratch folder could not be removed. Requests remain blocked.")
    case .storageUnverified:
        studioText("CamStudio could not verify provider request ownership storage. Requests remain blocked.")
    }
}

func providerAdmissionResultText(_ result: ProviderAdmissionRecovery) -> String {
    switch result {
    case .clear:
        studioText("No stuck request was found. Provider requests are not blocked.")
    case .recovered:
        studioText("Stuck request cleared. The old process has stopped and provider requests can continue.")
    case .active:
        studioText("A provider request is currently running. Wait for it to finish, then check again.")
    case .blocked(let block):
        providerAdmissionMessage(block)
    }
}
