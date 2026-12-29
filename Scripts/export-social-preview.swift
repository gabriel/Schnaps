#!/usr/bin/env swift
import AppKit
import SwiftUI

// Run from the repository root. Use the same artwork and measurement as the drawing demo.
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let logo = NSImage(contentsOf: root.appendingPathComponent("website/dist/assets/logo.png"))!
let demo = NSImage(contentsOf: root.appendingPathComponent("website/media-source/drawing-frames/04-area.png"))!

struct SocialPreview: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(red: 0.055, green: 0.08, blue: 0.14)
            RadialGradient(colors: [.blue.opacity(0.28), .clear], center: .trailing, startRadius: 0, endRadius: 880)
            VStack(alignment: .leading, spacing: 40) {
                HStack(spacing: 16) {
                    Image(nsImage: logo).resizable().frame(width: 84, height: 84)
                    Text("Schnaps").font(.system(size: 48, weight: .semibold)).tracking(-1)
                }.offset(x: -14)
                Text("Screen ruler\nfor Mac").font(.system(size: 86, weight: .bold)).tracking(-3)
                Text("getschnaps.com").font(.system(size: 29, weight: .medium))
                    .foregroundStyle(Color(red: 0.54, green: 0.82, blue: 1))
            }.foregroundStyle(.white).offset(x: 86, y: 106)
            Image(nsImage: demo).resizable().interpolation(.high).scaledToFit()
                .frame(width: 520).offset(x: 621, y: 8)
        }.frame(width: 1200, height: 630).clipped()
    }
}

try MainActor.assumeIsolated {
    let renderer = ImageRenderer(content: SocialPreview())
    renderer.isOpaque = true
    let bitmap = NSBitmapImageRep(cgImage: renderer.cgImage!)
    let png = bitmap.representation(using: .png, properties: [:])!
    try png.write(to: root.appendingPathComponent("website/dist/assets/schnaps-preview.png"))
}
