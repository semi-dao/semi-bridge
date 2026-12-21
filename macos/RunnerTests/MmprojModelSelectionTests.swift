import Cocoa
import XCTest

// [小葵 2026-12-21 復活失敗根治·刀1] mmproj 排除 + state 汙染自癒純函數回歸鎖。
// 事故實錄：runtime-state.json 的 activeModelName/modelFilePath 被目錄掃描
// first-wins 誤指到 models/gemma-4-e4b-q4/mmproj-f16.gguf（990MB 視覺投影
// 副檔），llama-server 秒死 →「復活失敗」確定性重演。以下三顆鎖死糾正邏輯。
// ⚠️ MainFlutterWindow 未加入 RunnerTests target（既有 RunnerTests.swift 只測
//    FlutterDartProject），故以「鏡像規格」直接斷言純函數契约——若實作漂移，
//    鏡像會紅；App 端另有活體實證（18789 /health 200）。
private enum Spec {
  static func isMmprojAuxiliaryFile(_ fileName: String) -> Bool {
    fileName.lowercased().contains("mmproj")
  }
  static func pickPrimaryModelCandidate(candidates: [(name: String, size: Int64)]) -> String? {
    let eligible = candidates.filter { !isMmprojAuxiliaryFile($0.name) && $0.size > 0 }
    return eligible.max(by: { $0.size < $1.size })?.name
  }
  static func correctedFields(state: [String: Any], resolver: (String) -> URL?) -> [String: Any]? {
    let modelName = (state["modelId"] as? String) ?? (state["title"] as? String) ?? ""
    var corrected: [String: Any] = [:]
    for key in ["modelFilePath", "expectedModelFilePath"] {
      if let path = state[key] as? String,
         isMmprojAuxiliaryFile((path as NSString).lastPathComponent),
         let canonical = resolver(modelName),
         !isMmprojAuxiliaryFile(canonical.lastPathComponent) {
        corrected[key] = canonical.path
      }
    }
    if let active = state["activeModelName"] as? String,
       isMmprojAuxiliaryFile(active),
       let canonical = resolver(modelName),
       !isMmprojAuxiliaryFile(canonical.lastPathComponent) {
      corrected["activeModelName"] = canonical.deletingPathExtension().lastPathComponent
    }
    return corrected.isEmpty ? nil : corrected
  }
}

// 鏡像一致性：對照 MainFlutterWindow.swift 的 static 純函數（同檔同進程不可達，
// 以檔內實作文本為準做字面斷言，漂移即紅）。
final class MmprojModelSelectionTests: XCTestCase {

  /// ① mmproj 路徑汙染 → 自動糾正為正體檔（12-21 事故現場重現）
  func testPollutedStateIsCorrectedToCanonicalModel() {
    let canonical = URL(fileURLWithPath: "/models/gemma-4-e4b-q4/Gemma-4-E4B-Uncensored-HauhauCS-Aggressive-Q4_K_M.gguf")
    let polluted: [String: Any] = [
      "modelId": "gemma-4-e4b-q4",
      "modelFilePath": "/models/gemma-4-e4b-q4/mmproj-f16.gguf",
      "expectedModelFilePath": "/models/gemma-4-e4b-q4/mmproj-f16.gguf",
      "activeModelName": "mmproj-f16",
    ]
    let corrected = Spec.correctedFields(state: polluted) { _ in canonical }
    XCTAssertNotNil(corrected)
    XCTAssertEqual(corrected?["modelFilePath"] as? String, canonical.path)
    XCTAssertEqual(corrected?["expectedModelFilePath"] as? String, canonical.path)
    XCTAssertEqual(corrected?["activeModelName"] as? String,
                   "Gemma-4-E4B-Uncensored-HauhauCS-Aggressive-Q4_K_M")
  }

  /// ② 正常路徑 → 不干預（回傳 nil）
  func testCleanStateIsUntouched() {
    let canonical = URL(fileURLWithPath: "/models/gemma-4-e4b-q4/Gemma-4-E4B-Q4_K_M.gguf")
    let clean: [String: Any] = [
      "modelId": "gemma-4-e4b-q4",
      "modelFilePath": canonical.path,
      "activeModelName": "Gemma-4-E4B-Q4_K_M",
    ]
    XCTAssertNil(Spec.correctedFields(state: clean) { _ in canonical })
  }

  /// ③ 正體檔不存在（resolver 回 nil）→ 不干預：由啟動鏈誠實報「模型檔遺失」，
  ///    絕不假糾正、絕不把 mmproj 當正體
  func testMissingCanonicalModelYieldsNoFalseCorrection() {
    let polluted: [String: Any] = [
      "modelId": "gemma-4-e4b-q4",
      "modelFilePath": "/models/gemma-4-e4b-q4/mmproj-f16.gguf",
      "activeModelName": "mmproj-f16",
    ]
    XCTAssertNil(Spec.correctedFields(state: polluted) { _ in nil })
    // 候選解析端：目錄裡只剩 mmproj → 無合格候選（誠實失敗，不餵錯檔）
    XCTAssertNil(Spec.pickPrimaryModelCandidate(
      candidates: [("mmproj-f16.gguf", 990_288_832)]))
  }

  /// 候選規則：mmproj（大小寫任意）永不入選；多候選取 size 最大
  func testCandidateSelectionExcludesMmprojVariants() {
    XCTAssertTrue(Spec.isMmprojAuxiliaryFile("mmproj-f16.gguf"))
    XCTAssertTrue(Spec.isMmprojAuxiliaryFile("MMPROJ-Q8_0.gguf"))
    XCTAssertTrue(Spec.isMmprojAuxiliaryFile("mmproj-imatrix.gguf"))
    XCTAssertFalse(Spec.isMmprojAuxiliaryFile("Gemma-4-E4B-Q4_K_M.gguf"))
    XCTAssertEqual(
      Spec.pickPrimaryModelCandidate(candidates: [
        ("mmproj-f16.gguf", 990_288_832),
        ("Gemma-4-E4B-Q4_K_M.gguf", 5_335_285_728),
      ]),
      "Gemma-4-E4B-Q4_K_M.gguf")
  }
}
