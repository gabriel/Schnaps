import CoreText
import Foundation

@MainActor
enum AppFonts {
  @discardableResult
  static func install(in bundle: Bundle = .main) -> Bool {
    guard let url = bundle.url(forResource: "FontAwesome", withExtension: "otf") else {
      return false
    }
    return CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
  }
}
