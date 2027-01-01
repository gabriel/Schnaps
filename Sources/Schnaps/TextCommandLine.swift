import Foundation
import MeasurementCore

enum TextCommandLine {
  static func runIfRequested() -> Bool {
    guard let status = run(arguments: Array(CommandLine.arguments.dropFirst()),
                           input: .standardInput, output: .standardOutput, errorOutput: .standardError)
    else { return false }
    if status != 0 { exit(status) }
    return true
  }

  /// A nil result hands control back to the graphical app.
  static func run(arguments: [String], input: FileHandle, output: FileHandle,
                  errorOutput: FileHandle) -> Int32? {
    guard arguments.first == "--convert" else { return nil }
    let formats: [String: TextEncodingFormat] = [
      "plain": .plain, "html": .html, "url": .url, "c": .cString, "bytes": .bytes,
      "nsdata": .nsData, "names": .named,
    ]
    guard let name = arguments.dropFirst().first, let format = formats[name] else {
      errorOutput.write(Data(
        "Usage: Schnaps --convert plain|html|url|c|bytes|nsdata|names [--decode] [text]; omitted text reads stdin.\n".utf8))
      return 2
    }
    let values = arguments.dropFirst(2)
    let decode = values.first == "--decode"
    let payload = values.dropFirst(decode ? 1 : 0)
    do {
      let text: String
      if payload.isEmpty {
        guard let decoded = String(validating: input.readDataToEndOfFile(), as: UTF8.self) else {
          throw TextCodecError.invalid("Standard input is not valid UTF-8.")
        }
        text = decoded
      } else {
        text = payload.joined(separator: " ")
      }
      let result = try decode ? TextCodec.decode(text, from: format) : TextCodec.encode(text, as: format)
      output.write(Data((result + "\n").utf8))
      return 0
    } catch {
      errorOutput.write(Data((error.localizedDescription + "\n").utf8))
      return 1
    }
  }
}
