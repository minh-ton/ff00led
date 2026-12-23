//
//  ProbeViewController.swift
//  ff00led
//
//  Created by Minh Ton on 23/12/26.
//

import UIKit

final class ProbeViewController: UITableViewController {
    private enum Section: Int, CaseIterable {
        case device
        case results
    }
    
    private let device = ProbeViewController.deviceDescription()
    private var network = NetworkState.current()
    private var outcomes: [ProbeTarget: ProbeOutcome] = [:]
    
    private lazy var runButton = UIBarButtonItem(
        title: "Run Again",
        primaryAction: UIAction { [weak self] _ in self?.runProbes() }
    )
    private lazy var copyButton = UIBarButtonItem(
        title: "Copy Report",
        primaryAction: UIAction { [weak self] _ in UIPasteboard.general.string = self?.report() }
    )
    
    init() {
        super.init(style: .insetGrouped)
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        title = "ff00led"
        navigationController?.navigationBar.prefersLargeTitles = true
        navigationController?.isToolbarHidden = false
        toolbarItems = [runButton, .flexibleSpace(), copyButton]
        tableView.allowsSelection = false
        runProbes()
    }
    
    // MARK: - Probing
    
    private func runProbes() {
        runButton.isEnabled = false
        copyButton.isEnabled = false
        network = .current()
        outcomes = [:]
        tableView.reloadData()
        
        DispatchQueue.global(qos: .userInitiated).async {
            for target in ProbeTarget.allCases {
                let outcome = LockdownProbe.run(target)
                DispatchQueue.main.async {
                    self.outcomes[target] = outcome
                    self.tableView.reloadData()
                }
            }
            DispatchQueue.main.async {
                self.runButton.isEnabled = true
                self.copyButton.isEnabled = true
            }
        }
    }
    
    private func report() -> String {
        let results = ProbeTarget.allCases.map { target in
            let (status, detail) = Self.describe(outcomes[target])
            return "\(target.title): \(status), \(detail)"
        }
        return ([device, network.summary, ""] + results).joined(separator: "\n")
    }
    
    // MARK: - Descriptions
    
    private static func describe(_ outcome: ProbeOutcome?) -> (status: String, detail: String) {
        switch outcome {
        case .reached(let serviceType, let milliseconds): return ("Reached", "\(serviceType), \(milliseconds) ms")
        case .dropped(let reason): return ("Dropped", reason)
        case .blocked(let reason): return ("Blocked", reason)
        case .skipped(let reason): return ("Skipped", reason)
        case nil: return ("Running", "Waiting for a result")
        }
    }
    
    private static func color(for outcome: ProbeOutcome?) -> UIColor {
        switch outcome {
        case .reached: return .systemGreen
        case .dropped: return .systemOrange
        case .blocked: return .systemRed
        case .skipped, nil: return .secondaryLabel
        }
    }
    
    private static func deviceDescription() -> String {
        let model = systemValue("hw.machine")
        let build = systemValue("kern.osversion")
        return "\(model), iOS \(UIDevice.current.systemVersion) (\(build))"
    }
    
    private static func systemValue(_ name: String) -> String {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return "unknown" }
        var value = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &value, &size, nil, 0) == 0 else { return "unknown" }
        return String(cString: value)
    }
    
    // MARK: - Table view
    
    override func numberOfSections(in tableView: UITableView) -> Int {
        Section.allCases.count
    }
    
    override func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        Section(rawValue: section) == .device ? 1 : ProbeTarget.allCases.count
    }
    
    override func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        Section(rawValue: section) == .device ? "Device" : "lockdownd, port 62078"
    }
    
    override func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard Section(rawValue: section) == .results else { return nil }
        return "Blocked means the connection failed. Dropped means it connected, but lockdownd did not answer."
    }
    
    override func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = UITableViewCell()
        var content = UIListContentConfiguration.subtitleCell()
        content.secondaryTextProperties.color = .secondaryLabel
        
        if Section(rawValue: indexPath.section) == .device {
            content.text = device
            content.secondaryText = network.summary
        } else {
            let target = ProbeTarget.allCases[indexPath.row]
            let outcome = outcomes[target]
            let (status, detail) = Self.describe(outcome)
            content.text = target.title
            content.textProperties.font = .monospacedSystemFont(ofSize: 15, weight: .regular)
            content.secondaryText = detail
            
            let statusLabel = UILabel()
            statusLabel.text = status
            statusLabel.textColor = Self.color(for: outcome)
            statusLabel.font = .preferredFont(forTextStyle: .headline)
            statusLabel.sizeToFit()
            cell.accessoryView = statusLabel
        }
        
        cell.contentConfiguration = content
        return cell
    }
}
