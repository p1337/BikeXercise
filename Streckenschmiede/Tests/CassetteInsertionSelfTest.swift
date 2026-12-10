import Foundation

@main struct CassetteInsertionSelfTest {
    static func main() {
        let range = 2...64
        var checks = 0
        func expect(_ condition: Bool, _ label: String) {
            precondition(condition, label)
            checks += 1
        }
        for high in 9...100 {
            for low in 8..<high {
                let a = [String(high), String(low)]
                for i in 0...2 {
                    let lo = i == 2 ? 8 : Int(a[i])! + 1
                    let hi = i == 0 ? 100 : Int(a[i-1])! - 1
                    let out = CassetteEditingCore.inserting(a, at: i, countRange: range)
                    expect((out != nil) == (lo <= hi), "availability")
                    if let out {
                        expect(out.count == 3, "count")
                        expect((lo...hi).contains(Int(out[i])!), "bounds")
                        expect(CassetteEditingCore.removing(out, at: i, countRange: range) == a, "lossless round trip")
                    }
                }
            }
        }
        expect(CassetteEditingCore.inserting(["12", "11"], at: 1, countRange: range) == nil, "no gap")
        expect(CassetteEditingCore.inserting(["11", "12"], at: 0, countRange: range) == nil, "invalid sequence")
        expect(CassetteEditingCore.inserting(["", "12"], at: 0, countRange: range) == nil, "invalid text")
        expect(CassetteEditingCore.inserting(["12", "12"], at: 0, countRange: range) == nil, "duplicate")
        expect(CassetteEditingCore.inserting(["12", "11"], at: -1, countRange: range) == nil, "negative index")
        expect(CassetteEditingCore.inserting(["12", "11"], at: 3, countRange: range) == nil, "large index")
        expect(CassetteEditingCore.inserting((8...71).reversed().map(String.init), at: 0, countRange: range) == nil, "max count")
        expect(CassetteEditingCore.removing(["12", "11"], at: 0, countRange: range) == nil, "min count")
        expect(CassetteEditingCore.removing(["48", " 40 ", "34"], at: 0, countRange: range) == [" 40 ", "34"], "preserve text")
        print("\(checks) cassette insertion/removal assertions passed")
    }
}
