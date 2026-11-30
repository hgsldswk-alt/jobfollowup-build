import CoreImage
import Foundation
import ImageIO
import XCTest

final class CoreTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testShareFieldsBeatTitleAndKeepPositionNumber() {
        let result = JobShareParser.parse(ShareInput(
            url: "https://www.linkedin.com/jobs/view/designer-9182/?trk=feed",
            title: "Noise at Old Company | LinkedIn", text: "岗位说明\nDescription",
            company: "槐序 Studio", role: "产品 Designer", location: "Tokyo", positionID: "9182"
        ))
        XCTAssertEqual(result.company, "槐序 Studio")
        XCTAssertEqual(result.role, "产品 Designer")
        XCTAssertEqual(result.source, "LinkedIn")
        XCTAssertEqual(result.location, "Tokyo")
        XCTAssertEqual(result.positionID, "9182")
        XCTAssertTrue(result.excerpt.contains("岗位说明"))
    }

    func testShareEmailSiteTitlesAndUnknownLinks() {
        let email = JobShareParser.parse(ShareInput(text: "Subject: Application received for UX Researcher at Cedar Labs.\nThanks!"))
        XCTAssertEqual(email.role, "UX Researcher")
        XCTAssertEqual(email.company, "Cedar Labs")
        XCTAssertEqual(email.source, "@email")
        let linkedIn = JobShareParser.parse(ShareInput(title: "Cedar Labs is hiring a UX Researcher in Tokyo | LinkedIn"))
        XCTAssertEqual(linkedIn.company, "Cedar Labs")
        XCTAssertEqual(linkedIn.role, "UX Researcher")
        let indeed = JobShareParser.parse(ShareInput(title: "Chef - Restaurant Company | Indeed"))
        XCTAssertEqual(indeed.company, "Restaurant Company")
        XCTAssertEqual(indeed.role, "Chef")
        let pasted = JobShareParser.parse(ShareInput(text: "Product Designer at Northline Studio"))
        XCTAssertEqual(pasted.company, "Northline Studio")
        XCTAssertEqual(pasted.role, "Product Designer")
        let mixed = JobShareParser.parse(ShareInput(text: "公司：林间 Studio\n職缺：iOS 工程师"))
        XCTAssertEqual(mixed.company, "林间 Studio")
        XCTAssertEqual(mixed.role, "iOS 工程师")
        let link = JobShareParser.parse(ShareInput(url: "https://www.indeed.com/viewjob?jk=abc"))
        XCTAssertEqual(link.source, "Indeed")
        XCTAssertEqual(link.positionID, "abc")
        XCTAssertFalse(link.requiredFilled)
        XCTAssertFalse(JobShareParser.parse(ShareInput(text: "Hello at 123")).requiredFilled)
        XCTAssertFalse(JobShareParser.parse(ShareInput(text: "https://lnkd.in/xyz")).requiredFilled)
    }

    func testSearchArchiveAndDuplicateNormalization() {
        var a = Application(company: " Ｃafé Studio ", role: "iOS-Engineer", status: .rejected, archived: true)
        var b = Application(company: "CafeStudio", role: "iOS Engineer")
        XCTAssertTrue(JobMatching.matches(a, b))
        XCTAssertEqual(JobMatching.search("café·studio", state: JobState(jobs: [a])).map(\.id), [a.id])
        b.role = "Designer"
        XCTAssertFalse(JobMatching.matches(a, b))
        a.url = "https://www.linkedin.com/jobs/view/programmer-123/?trk=feed"
        b.url = "https://jp.linkedin.com/jobs/view/123?utm_source=xyz"
        XCTAssertTrue(JobMatching.matches(a, b))
        b.url = "https://jp.linkedin.com/jobs/view/456"
        XCTAssertFalse(JobMatching.matches(a, b))
        a.url = "https://example.com/job/open/?utm_campaign=xyz&position=2"
        b.url = "https://www.example.com/job/open?position=2&ref=facebook"
        XCTAssertTrue(JobMatching.matches(a, b))
    }

    func testSevenCalendarDaysAcrossDSTAndFollowUpLifecycle() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        let applied = try XCTUnwrap(Day(iso: "2026-03-04"))
        var job = Application(company: "A", role: "B", applied: applied)
        XCTAssertEqual(job.follow.due(for: job, calendar: calendar)?.iso, "2026-03-11")
        job.status = .noReply
        XCTAssertEqual(job.follow.due(for: job, calendar: calendar)?.iso, "2026-03-11")
        let due = try XCTUnwrap(Day(iso: "2026-03-12"))
        var state = JobState(jobs: [job])
        XCTAssertEqual(state.due(on: due, calendar: calendar).map(\.id), [job.id])
        let logged = try XCTUnwrap(JobStore.change(job.id, in: &state, log: true, now: try XCTUnwrap(due.date())))
        XCTAssertEqual(state.jobs[0].due?.iso, "2026-03-19")
        try JobStore.undo(logged, in: &state)
        XCTAssertEqual(state.jobs[0].due?.iso, "2026-03-11")
        _ = try JobStore.change(job.id, in: &state, status: .interview)
        XCTAssertNil(state.jobs[0].due)
        state.jobs[0].follow.manualDate = due
        XCTAssertEqual(state.jobs[0].due, due)
        _ = try JobStore.change(job.id, in: &state, status: .offer)
        XCTAssertNil(state.jobs[0].due)
        XCTAssertNil(Application(company: "A", role: "No date", applied: nil).due)
    }

    func testNewInstallIsFreeAndLegacyDataKeepsThirtyDays() throws {
        let fresh = Entitlement(firstOpen: now)
        XCTAssertFalse(Launch.freePeriod)
        XCTAssertEqual(fresh.trialDays, 0)
        XCTAssertEqual(fresh.remainingDays(at: now), 0)
        XCTAssertFalse(fresh.hasPro(at: now))
        XCTAssertEqual(try JSONDecoder().decode(Entitlement.self, from: JSONEncoder().encode(fresh)), fresh)

        var previousJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(JobState(entitlement: fresh))) as? [String: Any])
        var previousEntitlement = try XCTUnwrap(previousJSON["entitlement"] as? [String: Any])
        previousEntitlement.removeValue(forKey: "trialDays")
        previousJSON["entitlement"] = previousEntitlement
        previousJSON["trialNoticeSeen"] = true
        let decoded = try JSONDecoder().decode(JobState.self, from: JSONSerialization.data(withJSONObject: previousJSON))
        let legacy = decoded.entitlement
        XCTAssertEqual(legacy.trialDays, 30)
        XCTAssertEqual(legacy.remainingDays(at: now), 30)
        XCTAssertTrue(legacy.hasPro(at: now.addingTimeInterval(30 * 86_400 - 1)))
        XCTAssertEqual(legacy.remainingDays(at: now.addingTimeInterval(30 * 86_400 - 1)), 1)
        XCTAssertFalse(legacy.hasPro(at: now.addingTimeInterval(30 * 86_400)))
        XCTAssertEqual(legacy.remainingDays(at: now.addingTimeInterval(30 * 86_400)), 0)
    }

    func testVerifiedLegacyReceiptUsesOriginalDateAndPurchaseUnlocksPermanently() {
        var entitlement = Entitlement(firstOpen: now)
        let restored = now.addingTimeInterval(-20 * 86_400)
        entitlement.verifiedTrial(restored)
        entitlement.verifiedTrial(now)
        XCTAssertEqual(entitlement.trialStart, restored)
        XCTAssertEqual(entitlement.remainingDays(at: now), 10)
        XCTAssertTrue(entitlement.hasPro(at: now))
        let later = now.addingTimeInterval(11 * 86_400)
        XCTAssertFalse(entitlement.hasPro(at: later))
        entitlement.purchasedPro = true
        XCTAssertTrue(entitlement.hasPro(at: later))

        let migrated = Entitlement(firstOpen: now, proStartedAt: now.addingTimeInterval(-86_400), trialDays: 30)
        XCTAssertEqual(migrated.remainingDays(at: now), 29)
    }

    func testFreeLimitKeepsExistingRecordsEditableAndStopsOnlyNewRecords() throws {
        var state = JobState()
        state.jobs = (1...JobStore.freeLimit).map { Application(company: "Company \($0)", role: "Research") }
        let new = Application(company: "Extra", role: "Research", status: .offer)
        XCTAssertThrowsError(try JobStore.save(new, into: &state, separate: false, now: now))
        let original = state.jobs[0]
        var revised = original
        revised.notes = "Still editable"
        try JobStore.save(revised, into: &state, separate: false, expected: original, now: now)
        XCTAssertEqual(state.jobs[0].notes, "Still editable")
        _ = try JobStore.change(original.id, in: &state, status: .rejected, now: now)
        _ = try JobStore.change(original.id, in: &state, status: .applied, now: now)
        _ = try JobStore.change(original.id, in: &state, archive: true, now: now)
        _ = try JobStore.change(original.id, in: &state, archive: false, now: now)
        XCTAssertThrowsError(try JobStore.save(new, into: &state, separate: false, now: now))
        state.entitlement.purchasedPro = true
        try JobStore.save(new, into: &state, separate: false, now: now)
        XCTAssertEqual(state.jobs.count, JobStore.freeLimit + 1)
    }

    func testPreviewUseIsIndependentAndPersisted() throws {
        var state = JobState()
        try state.usePreview(.csvExport, at: now)
        try state.usePreview(.theme, at: now)
        XCTAssertThrowsError(try state.usePreview(.csvExport, at: now))
        var loaded = try JSONDecoder().decode(JobState.self, from: JSONEncoder().encode(state))
        XCTAssertEqual(loaded.usedPreviews, [.csvExport, .theme])
        XCTAssertThrowsError(try loaded.usePreview(.theme, at: now))
        loaded.entitlement.purchasedPro = true
        XCTAssertNoThrow(try loaded.usePreview(.csvExport, at: now))
        XCTAssertFalse(loaded.usedPreviews?.contains(.charts) == true)
    }

    func testFreeCSVImportCannotBypassCapacityAndDoesNotUsePreviewOnFailure() throws {
        let rows = try CSVImport(Data("Company,Role\nExtra,Designer".utf8))
        var state = JobState(jobs: (1...JobStore.freeLimit).map { Application(company: "Old \($0)", role: "Research") })
        let baseline = state.jobs
        let preview = rows.preview(state: state, corrections: [:], skipping: [])
        XCTAssertThrowsError(try CSVImport.commit(preview, overwrite: [], baseline: baseline, state: &state, now: now))
        XCTAssertNil(state.usedPreviews)
        XCTAssertEqual(state.jobs, baseline)
        state.jobs.removeLast()
        let remaining = state.jobs
        XCTAssertEqual(try CSVImport.commit(preview, overwrite: [], baseline: remaining, state: &state, now: now), 1)
        XCTAssertTrue(state.usedPreviews?.contains(.csvImport) == true)
        XCTAssertEqual(state.jobs.count, JobStore.freeLimit)
    }

    func testConcurrentStoresCheckDuplicateAndCapInsideCommit() throws {
        let temporary = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temporary) }
        let store = JobStore(directory: temporary)
        _ = try store.update { state in
            state.jobs = (1...(JobStore.freeLimit - 1)).map { Application(company: "Old \($0)", role: "Research") }
        }
        DispatchQueue.concurrentPerform(iterations: 12) { index in
            let contender = Application(company: "Company \(index)", role: "Research")
            _ = try? JobStore(directory: temporary).update { try JobStore.save(contender, into: &$0, separate: false, now: now) }
        }
        let capped = try store.read()
        XCTAssertEqual(capped.jobs.count, JobStore.freeLimit)
        XCTAssertEqual(capped.jobs.filter { $0.events.first?.kind == .created }.count, 1)
        _ = try store.update { $0.entitlement.purchasedPro = true }
        DispatchQueue.concurrentPerform(iterations: 10) { _ in
            let contender = Application(company: "Same Company", role: "Same Role")
            _ = try? JobStore(directory: temporary).update { try JobStore.save(contender, into: &$0, separate: false) }
        }
        XCTAssertEqual(try store.read().jobs.filter { $0.company == "Same Company" }.count, 1)
    }

    func testCSVQuotedFieldsBOMFormulaAndStableRoundTrip() throws {
        let raw = "\u{FEFF}公司,職缺,投遞日期,備註,狀態\r\n\"Paper, Inc.\",Designer,,\"One\r\nTwo \"\"quoted\"\"\",未回覆\r\n"
        let file = try CSVImport(Data(raw.utf8))
        let draft = file.row(at: 0, cadence: CadenceTemplate())
        XCTAssertTrue(file.hasRequiredColumns)
        XCTAssertEqual(draft.job.company, "Paper, Inc.")
        XCTAssertEqual(draft.job.notes, "One\r\nTwo \"quoted\"")
        XCTAssertNil(draft.job.applied)
        XCTAssertEqual(draft.job.status, .noReply)
        var job = draft.job
        job.notes = "=HYPERLINK(\"example.com\")"
        job.excerpt = "'original apostrophe"
        job.follow.automatic = false
        let encoded = JobCSV.export([job])
        XCTAssertTrue(String(decoding: encoded, as: UTF8.self).contains("'=HYPERLINK"))
        let imported = try CSVImport(encoded)
        let roundTrip = imported.row(at: 0, cadence: CadenceTemplate()).job
        XCTAssertEqual(roundTrip, job)
        XCTAssertEqual(imported.preview(state: JobState(jobs: [job]), corrections: [:], skipping: []).first?.kind, .duplicate)
        XCTAssertThrowsError(try JobCSV.parse("Company,Role\n\"Unclosed"))
    }

    func testCSVConflictsInvalidDatesMappingAndAtomicImport() throws {
        let file = try CSVImport(Data("Company,Role,Applied Date,Status\nA,Engineer,04/05/2026,Applied\nB,Designer,2026-04-06,Offer\nB,Designer,2026-04-06,Offer\nC,Writer,,que?\nD,Editor,2026-02-30,Applied".utf8))
        var state = JobState(jobs: [Application(company: "B", role: "Designer")], entitlement: Entitlement(firstOpen: now))
        let rows = file.preview(state: state, corrections: [:], skipping: [])
        XCTAssertEqual(rows.map(\.kind), [.invalid, .conflict, .duplicate, .invalid, .invalid])
        XCTAssertEqual(rows.first?.row.problems, [.ambiguousDate])
        XCTAssertEqual(rows[3].row.problems, [.status])
        XCTAssertEqual(rows[4].row.problems, [.date])
        let baseline = state.jobs
        XCTAssertEqual(try CSVImport.commit(rows, overwrite: [], baseline: baseline, state: &state, now: now), 0)
        XCTAssertEqual(try CSVImport.commit(rows, overwrite: [1], baseline: baseline, state: &state, now: now), 1)
        XCTAssertEqual(state.jobs[0].id, baseline[0].id)
        XCTAssertEqual(state.jobs[0].status, .offer)
        XCTAssertNil(state.first(.offer))
        XCTAssertThrowsError(try CSVImport.commit(rows, overwrite: [1], baseline: baseline, state: &state, now: now))
        let updated = state.jobs
        XCTAssertEqual(try CSVImport.commit(rows, overwrite: [], baseline: updated, state: &state, now: now), 0)
        XCTAssertThrowsError(try CSVImport.commit(rows, overwrite: [1], baseline: updated, state: &state, now: now))
        var custom = try CSVImport(Data("Employer Name,Job Heading\nC,Designer".utf8))
        XCTAssertFalse(custom.hasRequiredColumns)
        custom.mapping[.company] = 0
        custom.mapping[.role] = 1
        XCTAssertEqual(custom.preview(state: state, corrections: [:], skipping: []).first?.kind, .new)
    }

    func testCadenceWhitelistsVersionAndDaysAndLeavesExistingDatesAlone() throws {
        let custom = CadenceTemplate(intervals: [10, 4, 1])
        XCTAssertEqual(try CadenceTemplate.decode(custom.code()), custom)
        XCTAssertThrowsError(try CadenceTemplate.decode("JF2:" + String(repeating: "A", count: 10)))
        XCTAssertThrowsError(try CadenceTemplate.decode("JF1:" + String(repeating: "A", count: 600)))
        XCTAssertThrowsError(try CadenceTemplate(intervals: [0, 12]).code())
        let extra = Data(#"{"version":1,"type":"follow-up","intervals":[7],"pro":true}"#.utf8)
            .base64EncodedString().replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
        XCTAssertThrowsError(try CadenceTemplate.decode("JF1:" + extra))
        var state = JobState(entitlement: Entitlement(firstOpen: now, purchasedPro: true))
        try JobStore.save(Application(company: "Old", role: "Designer"), into: &state, separate: false, now: now)
        state.settings.cadence = custom
        try JobStore.save(Application(company: "New", role: "Designer"), into: &state, separate: false, now: now)
        XCTAssertEqual(state.jobs.map { $0.follow.intervals }, [[7, 7], [10, 4, 1]])
    }

    func testReminderAggregatesAndStopsAtExpiry() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let day = try XCTUnwrap(Day(iso: "2026-07-01"))
        let noon = try XCTUnwrap(day.date(in: calendar))
        let early = noon.addingTimeInterval(-4 * 3600)
        var job = Application(company: "A", role: "B", applied: day.adding(-7, calendar: calendar))
        var state = JobState(jobs: [job], entitlement: Entitlement(firstOpen: noon.addingTimeInterval(-30 * 86_400), trialDays: 30))
        job.id = UUID()
        job.follow.manualDate = day
        state.jobs.append(job)
        let schedule = Reminders.schedule(state, from: early, calendar: calendar)
        XCTAssertEqual(schedule.count, 1)
        XCTAssertEqual(schedule.first?.count, 2)
        XCTAssertEqual(calendar.component(.hour, from: try XCTUnwrap(schedule.first?.date)), 9)
        XCTAssertTrue(Reminders.schedule(state, from: noon, calendar: calendar).isEmpty)
    }

    func testFreeReminderIsOnDueDateAndAdvancedReminderAddsEarlierAlert() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let due = try XCTUnwrap(Day(iso: "2026-07-03"))
        let now = try XCTUnwrap(due.adding(-2, calendar: calendar).date(in: calendar))
        var job = Application(company: "A", role: "B")
        job.follow.manualDate = due
        var state = JobState(jobs: [job])
        state.settings.earlyReminder = true
        state.settings.repeatReminders = false
        state.settings.reminderHour = 14
        let basic = Reminders.schedule(state, from: now, calendar: calendar)
        XCTAssertEqual(basic.map { Day($0.date, calendar: calendar) }, [due])
        XCTAssertEqual(calendar.component(.hour, from: try XCTUnwrap(basic.first?.date)), 9)

        state.entitlement.purchasedPro = true
        let advanced = Reminders.schedule(state, from: now, calendar: calendar)
        XCTAssertEqual(advanced.map { Day($0.date, calendar: calendar) }, [due.adding(-1, calendar: calendar), due])
        XCTAssertEqual(advanced.map { calendar.component(.hour, from: $0.date) }, [14, 14])
    }

    func testMilestonesAndReviewNeedValidMilestoneAndThreeDays() throws {
        var state = JobState(entitlement: Entitlement(firstOpen: now))
        let job = Application(company: "A", role: "B", applied: Day(now))
        try JobStore.save(job, into: &state, separate: false, now: now)
        _ = try JobStore.change(job.id, in: &state, status: .interview, now: now)
        XCTAssertNotNil(state.first(.interview))
        XCTAssertFalse(state.canRequestReview(version: "1"))
        let next = now.addingTimeInterval(86_400)
        try JobStore.save(Application(company: "Another", role: "B"), into: &state, separate: false, now: next)
        let later = next.addingTimeInterval(86_400)
        let change = try XCTUnwrap(JobStore.change(job.id, in: &state, status: .offer, now: later))
        XCTAssertNotNil(state.first(.offer))
        XCTAssertTrue(state.canRequestReview(version: "1"))
        state.reviewedVersions.append("1")
        XCTAssertFalse(state.canRequestReview(version: "1"))
        XCTAssertTrue(state.canRequestReview(version: "2"))
        try JobStore.undo(change, in: &state, now: later)
        XCTAssertNil(state.first(.offer))
        XCTAssertFalse(state.canRequestReview(version: "2"))
    }

    func testSharePNGDimensionsQRAndPrivateFields() throws {
        let date = now
        var p = Application(company: "SECRET COMPANY", role: "SECRET ROLE", applied: Day(date), notes: "SECRET NOTES")
        p.events = [StatusEvent(kind: .status, date: date, status: .interview)]
        let counts = ProgressCounts.month(date, jobs: [p])
        XCTAssertEqual(counts, ProgressCounts(applied: 1, interviews: 1, offers: 0))
        let card = ProgressCard(month: "January 2027", counts: counts, downloadURL: Launch.placeholderURL)
        let data = try card.png()
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth as String] as? Int, 1080)
        XCTAssertEqual(properties[kCGImagePropertyPixelHeight as String] as? Int, 1350)
        XCTAssertNil(properties[kCGImagePropertyGPSDictionary as String])
        XCTAssertNil(properties[kCGImagePropertyIPTCDictionary as String])
        let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any] ?? [:]
        XCTAssertNil(exif[kCGImagePropertyExifDateTimeOriginal as String])
        XCTAssertNil(exif[kCGImagePropertyExifLensModel as String])
        let tiff = properties[kCGImagePropertyTIFFDictionary as String] as? [String: Any] ?? [:]
        XCTAssertNil(tiff[kCGImagePropertyTIFFMake as String])
        XCTAssertNil(tiff[kCGImagePropertyTIFFModel as String])
        let decoded = try XCTUnwrap(CIImage(data: data))
        let detector = try XCTUnwrap(CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        let messages = detector.features(in: decoded).compactMap { ($0 as? CIQRCodeFeature)?.messageString }
        XCTAssertEqual(messages, [Launch.placeholderURL.absoluteString])
        XCTAssertFalse(card.caption.contains("SECRET"))
        XCTAssertTrue(card.caption.contains(ProgressCard.topics))
    }

    func testUnitBundleContainsEnglishAndLocalizedKeys() {
        XCTAssertNotEqual(L.t("field.company"), "field.company")
        XCTAssertNotEqual(L.t("notification.body"), "notification.body")
    }
}
