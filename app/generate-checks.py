from pathlib import Path
import re
root=Path(__file__).parent
src=(root/'Tests/CopperCoreTests/CoreTests.swift').read_text().replace('import XCTest','import Foundation',1).replace('@testable import CopperCore','import CopperCore').replace('final class CoreTests:XCTestCase','final class CoreTests').replace('final class CoreTests: XCTestCase','final class CoreTests')
compat='''
struct AssertionFailure: Error { let message: String }
var failures: [String] = []
func XCTAssertTrue(_ b: @autoclosure () throws -> Bool, file: StaticString=#filePath, line: UInt=#line) rethrows {if try !b(){failures.append("True assertion at line \\(line)")}}
func XCTAssertFalse(_ b: @autoclosure () throws -> Bool, file: StaticString=#filePath, line: UInt=#line) rethrows {if try b(){failures.append("False assertion at line \\(line)")}}
func XCTAssertEqual<T: Equatable>(_ a: @autoclosure () throws -> T,_ b: @autoclosure () throws -> T,file: StaticString=#filePath,line: UInt=#line) rethrows {let x=try a(),y=try b();if x != y {failures.append("Equality assertion at line \\(line): \\(x) != \\(y)")}}
func XCTAssertEqual(_ a: @autoclosure () throws -> Double,_ b: @autoclosure () throws -> Double, accuracy:Double,file: StaticString=#filePath,line: UInt=#line) rethrows {let x=try a(),y=try b();if !x.isFinite || !y.isFinite || abs(x-y)>accuracy{failures.append("Accuracy assertion at line \\(line): \\(x) != \\(y)")}}
func XCTAssertGreaterThan<T: Comparable>(_ a:T,_ b:T,file: StaticString=#filePath,line: UInt=#line){if a<=b{failures.append("Greater-than assertion at line \\(line)")}}
func XCTAssertThrowsError<T>(_ b: @autoclosure () throws -> T,file: StaticString=#filePath,line: UInt=#line){do{_=try b();failures.append("Expected error at line \\(line)")}catch{}}
func XCTUnwrap<T>(_ v:T?)throws->T{guard let v else{throw AssertionFailure(message:"Missing value")};return v}
/// Thrown by a check that cannot run on this platform; reported as SKIP, not as a failure.
struct XCTSkip: Error { let message: String; init(_ message: String) { self.message = message } }
'''
methods=re.findall(r'func (test\w+)\(\)([^{]*)\{',src)
names=[name for name,_ in methods]
throwing={name for name,signature in methods if 'throws' in signature}
runner='\nlet suite=CoreTests()\nlet tests:[(String,() throws->Void)] = [\n'+',\n'.join(f'("{n}", {{ {"try " if n in throwing else ""}suite.{n}() }})' for n in names)+''']
var report:[[String:Any]]=[]
for (name,run) in tests {let before=failures.count;let start=Date();var skipped:String?=nil;do{try run()}catch let skip as XCTSkip{skipped=skip.message}catch{failures.append(error.localizedDescription)};let errors=Array(failures.dropFirst(before));var entry:[String:Any]=["name":name,"passed":errors.isEmpty,"errors":errors,"seconds":Date().timeIntervalSince(start)];if let skipped{entry["skipped"]=skipped};report.append(entry);print("\\(!errors.isEmpty ? "FAIL" : skipped != nil ? "SKIP" : "PASS") \\(name) \\(skipped ?? errors.joined(separator:"; "))")}
let json=try JSONSerialization.data(withJSONObject:report,options:[.prettyPrinted,.sortedKeys]);if CommandLine.arguments.count>1{try json.write(to:URL(fileURLWithPath:CommandLine.arguments[1]))}
print("\\(report.filter { $0["passed"] as? Bool == true && $0["skipped"] == nil }.count)/\\(report.count) checks; \\(report.filter { $0["skipped"] != nil }.count) skipped; \\(failures.count) assertion failures")
exit(failures.isEmpty ? 0:1)
'''
(root/'Checks').mkdir(exist_ok=True)
(root/'Checks/main.swift').write_text(src+'\n'+compat+runner)
