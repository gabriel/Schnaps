import Foundation

public enum TextEncodingFormat: String, CaseIterable, Sendable {
  case plain = "Plain text"
  case html = "HTML entities"
  case url = "URL encoding"
  case cString = "C string"
  case bytes = "UTF-8 bytes"
  case nsData = "NSData"
  case named = "Unicode names"
}
public enum TextCodecError: Error, LocalizedError {
  case invalid(String)
  public var errorDescription: String? {
    if case .invalid(let text) = self { return text }
    return nil
  }
}
public enum TextCodec {
  public static func encode(_ text: String, as format: TextEncodingFormat) -> String {
    switch format {
    case .plain: return text
    case .url:
      return text.addingPercentEncoding(
        withAllowedCharacters: CharacterSet(
          charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~"))
        ?? text
    case .html:
      return text.unicodeScalars.map { scalar in
        switch scalar.value {
        case 38: "&amp;"
        case 60: "&lt;"
        case 62: "&gt;"
        case 34: "&quot;"
        case 39: "&#39;"
        case 32...126: String(scalar)
        default: "&#x\(String(scalar.value,radix:16).uppercased());"
        }
      }.joined()
    case .cString:
      return "\""
        + text.unicodeScalars.map { s in
          switch s.value {
          case 7: "\\a"
          case 8: "\\b"
          case 9: "\\t"
          case 10: "\\n"
          case 11: "\\v"
          case 12: "\\f"
          case 13: "\\r"
          case 34: "\\\""
          case 63: "\\?"  // Prevent C trigraphs such as ??/ from changing the literal.
          case 92: "\\\\"
          case 32...126: String(s)
          case 0...31, 127...159:
            // C before C23 rejects control characters in universal character names.
            // Three octal digits per UTF-8 byte keep a following digit separate.
            String(s).utf8.map { String(format: "\\%03o", UInt32($0)) }.joined()
          case 0...0xffff: String(format: "\\u%04X", s.value)
          default: String(format: "\\U%08X", s.value)
          }
        }.joined() + "\""
    case .bytes: return text.utf8.map { String(format: "%02X", $0) }.joined(separator: " ")
    case .nsData: return "<" + text.utf8.map { String(format: "%02x", $0) }.joined() + ">"
    case .named:
      return text.unicodeScalars.map {
        String(format: "U+%04X", $0.value) + " " + ($0.properties.name ?? "UNNAMED")
      }.joined(separator: "\n")
    }
  }
  public static func decode(_ text: String, from format: TextEncodingFormat) throws -> String {
    switch format {
    case .plain: return text
    case .url:
      // Foundation on older systems consumes a leading percent-encoded UTF-8 BOM.
      // Decode escapes as bytes so U+FEFF survives at every position.
      func hexDigit(_ byte: UInt8) -> UInt8? {
        switch byte {
        case 48...57: byte - 48
        case 65...70: byte - 65 + 10
        case 97...102: byte - 97 + 10
        default: nil
        }
      }
      var input = text.utf8.makeIterator()
      var output: [UInt8] = []
      output.reserveCapacity(text.utf8.count)
      while let byte = input.next() {
        if byte == UInt8(ascii: "%") {
          guard let high = input.next().flatMap(hexDigit), let low = input.next().flatMap(hexDigit) else {
            throw TextCodecError.invalid("Invalid percent encoding.")
          }
          output.append(high << 4 | low)
        } else {
          output.append(byte)
        }
      }
      guard let result = String(validating: output, as: UTF8.self) else {
        throw TextCodecError.invalid("Invalid percent encoding.")
      }
      return result
    case .bytes, .nsData:
      let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
      let bytes = value.hasPrefix("<") && value.hasSuffix(">") ? value.dropFirst().dropLast() : value[...]
      let hex = bytes.filter { !$0.isWhitespace }
      guard hex.count % 2 == 0, hex.allSatisfy({ $0.isHexDigit }) else {
        throw TextCodecError.invalid("Enter pairs of hexadecimal UTF-8 bytes.")
      }
      var data = Data()
      var index = hex.startIndex
      while index < hex.endIndex {
        let next = hex.index(index, offsetBy: 2)
        // isHexDigit also accepts full-width characters that UInt8 cannot parse.
        guard let byte = UInt8(hex[index..<next], radix: 16) else {
          throw TextCodecError.invalid("Enter pairs of hexadecimal UTF-8 bytes.")
        }
        data.append(byte)
        index = next
      }
      guard let decoded = String(validating: data, as: UTF8.self) else {
        throw TextCodecError.invalid("These bytes are not valid UTF-8.")
      }
      return decoded
    case .html:
      let regex = try NSRegularExpression(
        pattern: "&(#[xX][0-9a-fA-F]+|#[0-9]+|[A-Za-z][A-Za-z0-9]+);")
      let source = text as NSString
      // Append untouched UTF-16 ranges once. Editing the entire string per reference is quadratic.
      var result = ""
      var start = 0
      for match in regex.matches(in: text, range: NSRange(location: 0, length: source.length)) {
        let entity = source.substring(with: match.range(at: 1))
        var decoded: String?
        if entity.hasPrefix("#") {
          let hex = entity.lowercased().hasPrefix("#x")
          let number = String(entity.dropFirst(hex ? 2 : 1))
          if let code = UInt32(number, radix: hex ? 16 : 10), let scalar = Unicode.Scalar(code) {
            decoded = String(scalar)
          } else {
            throw TextCodecError.invalid("Invalid HTML Unicode character reference.")
          }
        } else {
          decoded = HTMLEntities.values[entity]
        }
        if let decoded {
          if start < match.range.location {
            result += source.substring(with: NSRange(location: start, length: match.range.location - start))
          }
          result += decoded
          start = NSMaxRange(match.range)
        }
      }
      if start == 0 { return text }
      result += source.substring(from: start)
      return result
    case .cString:
      var input = Array(text.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars)
      if input.first == "\"" && input.last == "\"" && input.count >= 2 {
        input.removeFirst()
        input.removeLast()
      }
      var output = Data()
      var index = 0
      func append(_ scalar: Unicode.Scalar) { output.append(contentsOf: String(scalar).utf8) }
      while index < input.count {
        let scalar = input[index]
        index += 1
        if scalar != "\\" {
          append(scalar)
          continue
        }
        guard index < input.count else { throw TextCodecError.invalid("Incomplete C escape.") }
        let escape = input[index]
        index += 1
        if (48...55).contains(escape.value) {
          var octal = String(escape)
          while index < input.count, octal.count < 3, (48...55).contains(input[index].value) {
            octal += String(input[index])
            index += 1
          }
          guard let byte = UInt8(octal, radix: 8) else {
            throw TextCodecError.invalid("Octal escape is outside the byte range.")
          }
          output.append(byte)
          continue
        }
        let simple: [Unicode.Scalar: Unicode.Scalar] = [
          "n": "\n", "r": "\r", "t": "\t", "\\": "\\", "\"": "\"", "'": "'", "b": "\u{8}",
          "f": "\u{c}", "v": "\u{b}", "a": "\u{7}", "?": "?",
        ]
        if let value = simple[escape] {
          append(value)
          continue
        }
        if escape == "x" {
          var hex = ""
          while index < input.count, String(input[index]).allSatisfy(\.isHexDigit) {
            hex += String(input[index])
            index += 1
          }
          guard !hex.isEmpty, let byte = UInt8(hex, radix: 16) else {
            throw TextCodecError.invalid("Hex escape is outside the byte range.")
          }
          output.append(byte)
          continue
        }
        let count = escape == "u" ? 4 : escape == "U" ? 8 : 0
        let digits = input[index...].prefix(count)
        guard count > 0, digits.count == count,
          let value = hexScalar(String(String.UnicodeScalarView(digits)))
        else { throw TextCodecError.invalid("Invalid C escape or Unicode scalar.") }
        append(value)
        index += count
      }
      guard let result = String(validating: output, as: UTF8.self) else {
        throw TextCodecError.invalid("Escaped bytes are not valid UTF-8.")
      }
      return result
    case .named:
      var output = String.UnicodeScalarView()
      for line in text.split(whereSeparator: \.isNewline) {
        guard let token = line.split(whereSeparator: \.isWhitespace).first, token.hasPrefix("U+"),
          let scalar = hexScalar(token.dropFirst(2))
        else {
          throw TextCodecError.invalid(
            "Each line must begin with a Unicode code point, for example U+0041.")
        }
        output.append(scalar)
      }
      return String(output)
    }
  }
  private static func hexScalar(_ digits: some StringProtocol) -> Unicode.Scalar? {
    // Integer parsers accept signs, which are not valid in Unicode escapes.
    guard digits.allSatisfy(\.isHexDigit), let code = UInt32(digits, radix: 16) else { return nil }
    return Unicode.Scalar(code)
  }

  public static func repairMojibake(_ text: String) -> String? {
    guard let bytes = text.data(using: .windowsCP1252),
      let decoded = String(validating: bytes, as: UTF8.self), decoded != text
    else { return nil }
    return decoded
  }
}
