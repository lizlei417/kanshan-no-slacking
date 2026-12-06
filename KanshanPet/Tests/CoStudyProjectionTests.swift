import Foundation

@main
struct CoStudyProjectionTests {
    static func main() {
        let epoch = UUID().uuidString
        var run = FocusRun(name: "Private task", duration: 1500, limit: 180, mode: .apps,
                           apps: ["private.example.app"], sites: [], researchAllowed: true, autoReturn: false)
        run.effective = 144.8
        let studying = CoStudyFocus.project(run: run, attention: .study, epoch: epoch)
        assert(studying.phase=="focusing" && studying.seconds==144 && studying.advancing && studying.animation=="anim.study.write")
        assert(!studying.projection.contains("Private") && !studying.projection.contains("private.example"))
        let reading = CoStudyFocus.project(run: run, attention: .research, epoch: epoch)
        assert(reading.activity=="research" && reading.animation=="anim.study.read_turn" && reading.advancing)
        run.debt = 160
        let warning = CoStudyFocus.project(run:run,attention:.violation,epoch:epoch)
        assert(warning.phase=="warning" && !warning.advancing && warning.seconds==144)
        assert(warning.animation=="anim.warning.concerned")
        run.debt = 172
        assert(CoStudyFocus.project(run:run,attention:.violation,epoch:epoch).animation=="anim.warning.urgent")
        assert(CoStudyFocus.project(run:run,attention:.neutral,epoch:epoch).phase=="break")
        run.result = .perfect
        let complete = CoStudyFocus.project(run:run,attention:.study,epoch:epoch)
        assert(complete.phase=="succeeded" && complete.quality=="perfect" && !complete.advancing)
        run.result = .early
        assert(CoStudyFocus.project(run:run,attention:.study,epoch:epoch).seconds==0)
        print("Co-study projection assertions passed")
    }
}
