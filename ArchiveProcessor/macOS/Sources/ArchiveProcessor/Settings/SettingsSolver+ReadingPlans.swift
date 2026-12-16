import Foundation
import ProcessorCore

extension SettingsSolver {
    static let routedKinds: [PageKindName] = [.typewritten, .printed, .handwritten]

    struct ReadingPlan {
        let fallback: Cand
        let byKind: [PageKindName: Cand]
        let accuracy: Double
        let hours: Double
        let usd: Double
        let weeklyPoints: Double

        var id: String {
            ([fallback.id] + SettingsSolver.routedKinds.map { byKind[$0]?.id ?? "" }).joined(separator: "|")
        }

        func fits(_ limits: SolveState) -> Bool {
            hours <= limits.hours + 1e-9 && usd <= limits.ceiling + 1e-9
                && weeklyPoints <= limits.weeklyPlanLimit + 1e-9
        }
    }

    /// Each group shares a connection the runtime can use for the entire batch. Costs are accumulated by
    /// page share before timing the workflow once, so its per-document and output work is never counted twice.
    func readingPlans(readers: [Cand], defaults: [Cand], defaultShare: Double, routeByKind: Bool = true,
                      hours: (Cand, Double, Double) -> Double) -> [ReadingPlan] {
        let mix = answers.mix.filter { $0.value > 0 }.sorted { $0.key < $1.key }
        let strata = answers.strata.filter { $0.value > 0 }.sorted { $0.key < $1.key }
        let total = mix.reduce(0) { $0 + $1.value } + strata.reduce(0) { $0 + $1.value }
        let classified = total > 0 ? (1 - min(1, max(0, defaultShare))) / total : 0
        func score(_ c: Cand, kind: String) -> Double? {
            let key = kind == "handwritten" ? "hands16" : kind
            return c.route.strict(key) ?? c.route.figure(key)
        }
        let kinds = routeByKind ? Self.routedKinds.filter { classified * (answers.mix[$0.rawValue] ?? 0) > 0 } : []
        let parts = kinds.map { kind in
            (kind, classified * (answers.mix[kind.rawValue] ?? 0))
        }
        let fallbackWeight = max(0, 1 - parts.reduce(0) { $0 + $1.1 })
        let extraMix = mix.filter { key, _ in !kinds.contains { $0.rawValue == key } }
        let usable = readers.filter { $0.blockers.isEmpty }
        var plans: [ReadingPlan] = []
        for fallback in defaults where fallback.blockers.isEmpty {
            let fallbackScore = fallback.route.strict("overall") ?? fallback.route.figure("overall") ?? fallback.value
            var baseAccuracy = fallbackScore * fallbackWeight
            for (kind, share) in extraMix {
                baseAccuracy += ((score(fallback, kind: kind) ?? fallbackScore) - fallbackScore) * share * classified
            }
            for (stratum, share) in strata {
                baseAccuracy += ((fallback.route.publicStrict(stratum) ?? fallbackScore) - fallbackScore) * share * classified
            }
            let options = usable.contains(where: { $0.id == fallback.id }) ? usable : usable + [fallback]
            func visit(_ index: Int, byKind: [PageKindName: Cand], accuracy: Double, readHours: Double,
                       visionShare: Double, usd: Double, weekly: Double) {
                guard index < parts.count else {
                    plans.append(ReadingPlan(fallback: fallback, byKind: byKind, accuracy: accuracy,
                                             hours: hours(fallback, readHours, visionShare), usd: usd, weeklyPoints: weekly))
                    return
                }
                let (kind, share) = parts[index]
                for c in options {
                    let measured = score(c, kind: kind.rawValue)
                    guard let value = measured ?? (c.id == fallback.id ? fallbackScore : nil) else { continue }
                    let vision = c.id == "apple-vision"
                    var choices = byKind
                    choices[kind] = c
                    visit(index + 1, byKind: choices, accuracy: accuracy + value * share,
                          readHours: readHours + (vision ? 0 : c.hours * share),
                          visionShare: visionShare + (vision ? share : 0),
                          usd: usd + c.usd * share, weekly: weekly + c.weeklyPoints * share)
                }
            }
            let vision = fallback.id == "apple-vision"
            visit(0, byKind: [:], accuracy: baseAccuracy, readHours: vision ? 0 : fallback.hours * fallbackWeight,
                  visionShare: vision ? fallbackWeight : 0, usd: fallback.usd * fallbackWeight,
                  weekly: fallback.weeklyPoints * fallbackWeight)
        }
        return plans
    }

    /// A frontier point cannot improve time or cost without giving up accuracy or another resource.
    static func readingFrontier(_ plans: [ReadingPlan]) -> [ReadingPlan] {
        let ordered = plans.sorted {
            (-$0.accuracy, $0.hours, $0.usd, $0.weeklyPoints, -$0.fallback.value, $0.id)
                < (-$1.accuracy, $1.hours, $1.usd, $1.weeklyPoints, -$1.fallback.value, $1.id)
        }
        var frontier: [ReadingPlan] = []
        for plan in ordered {
            if frontier.contains(where: {
                $0.hours <= plan.hours + 1e-9 && $0.usd <= plan.usd + 1e-9 && $0.weeklyPoints <= plan.weeklyPoints + 1e-9
            }) { continue }
            frontier.append(plan)
        }
        return frontier
    }

    static func preferredReadingPlan(_ frontier: [ReadingPlan], preference: SettingsPreference) -> ReadingPlan? {
        guard let best = frontier.first else { return nil }
        switch preference {
        case .bestMeasured: return best
        case .lowerCost:
            return frontier.min { ($0.usd, -$0.accuracy, $0.hours) < ($1.usd, -$1.accuracy, $1.hours) }
        case .lessTime:
            // Keep the best measured accuracy achievable in the faster half of the available time range.
            let fastest = frontier.map(\.hours).min() ?? best.hours
            let midpoint = fastest + (best.hours - fastest) / 2
            return frontier.first { $0.hours <= midpoint + 1e-9 }
        }
    }
}
