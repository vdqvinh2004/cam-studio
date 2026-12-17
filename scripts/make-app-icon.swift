import Foundation

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("Usage: swift scripts/make-app-icon.swift <resources-directory>\n".utf8))
    exit(2)
}
let icon = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent("AppIcon.icon", isDirectory: true)
let assets = icon.appendingPathComponent("Assets", isDirectory: true)
try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)

// CamStudio's clapperboard lives on a whole orange, with no lettering.
let orange = """
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024">
  <defs><radialGradient id="peel" cx="32%" cy="28%" r="76%">
    <stop offset="0" stop-color="#FFC864"/><stop offset=".54" stop-color="#FF9A1F"/><stop offset="1" stop-color="#C9520A"/>
  </radialGradient></defs>
  <ellipse cx="512" cy="823" rx="246" ry="37" fill="#3C240F" opacity=".18"/>
  <circle cx="512" cy="553" r="283" fill="url(#peel)"/>
  <path d="M510 295Q493 253 504 210" stroke="#754321" stroke-width="24" stroke-linecap="round" fill="none"/>
  <path d="M514 244C552 119 640 151 714 119C682 216 621 269 514 244Z" fill="#2E8B3A"/>
  <path d="M522 239Q608 219 676 155" stroke="#B7E086" stroke-width="8" fill="none"/>
  <path d="M278 520Q285 447 326 404" stroke="#FFF1D8" stroke-width="13" stroke-linecap="round" opacity=".54" fill="none"/>
  <rect x="339" y="504" width="346" height="215" rx="34" fill="#50270E"/>
  <path d="M485 566L485 657L568 612Z" fill="#FFE9BF"/>
  <g transform="rotate(-14 350 514)">
    <rect x="341" y="449" width="351" height="71" rx="15" fill="#50270E"/>
    <path d="M396 449H439L402 520H359ZM504 449H547L510 520H467ZM613 449H656L619 520H576Z" fill="#FFE9BF"/>
  </g>
</svg>
"""
let stars = """
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" fill="#FFF8EC" opacity=".62">
  <circle cx="184" cy="246" r="6"/><circle cx="311" cy="178" r="4"/>
  <circle cx="785" cy="234" r="6"/><circle cx="829" cy="334" r="4"/>
  <circle cx="174" cy="728" r="4"/><circle cx="841" cy="704" r="5"/>
</svg>
"""
func gradient(_ colors: [UInt32]) -> String {
    let values = colors.map { color in
        let rgb = [16, 8, 0].map { String(format: "%.5f", Double(color >> $0 & 255) / 255) }
        return "\"extended-srgb:\(rgb.joined(separator: ",")),1.00000\""
    }
    return "{ \"linear-gradient\" : [ \(values.joined(separator: ", ")) ] }"
}
let manifest = """
{
  "fill-specializations" : [
    { "value" : \(gradient([0xFFF8EC, 0xFDE9CC])) },
    { "appearance" : "dark", "value" : \(gradient([0x2D3D80, 0x0B1029])) }
  ],
  "groups" : [ {
    "layers" : [
      { "name" : "Orange clapperboard", "image-name" : "orange.svg", "glass" : false },
      { "name" : "Stars", "image-name" : "stars.svg", "glass" : false,
        "hidden-specializations" : [ { "value" : true }, { "appearance" : "dark", "value" : false } ] }
    ]
  } ],
  "supported-platforms" : { "squares" : [ "macOS" ] }
}
"""
for (value, destination) in [(orange, assets.appendingPathComponent("orange.svg")),
                             (stars, assets.appendingPathComponent("stars.svg")),
                             (manifest, icon.appendingPathComponent("icon.json"))] {
    try (value + "\n").write(to: destination, atomically: true, encoding: .utf8)
}
