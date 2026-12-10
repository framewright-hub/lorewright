import Foundation
import Vision
import ImageIO
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let src = CGImageSourceCreateWithURL(url as CFURL, nil)!
let img = CGImageSourceCreateImageAtIndex(src, 0, nil)!
let r = VNDetectRectanglesRequest(); r.maximumObservations = 12; r.minimumSize = 0.05; r.minimumAspectRatio = 0.1; r.quadratureTolerance = 10; r.minimumConfidence = 0.5
let t = VNRecognizeTextRequest(); t.recognitionLevel = .accurate
try! VNImageRequestHandler(cgImage: img, options: [:]).perform([r, t])
for o in r.results ?? [] { let b = o.boundingBox; print(String(format: "rect x%.2f y%.2f w%.2f h%.2f conf %.2f", b.minX, 1 - b.maxY, b.width, b.height, o.confidence)) }
for o in (t.results ?? []).prefix(40) { let b = o.boundingBox; print(String(format: "text '%@' x%.2f y%.2f w%.2f h%.2f", o.topCandidates(1).first?.string ?? "", b.minX, 1 - b.maxY, b.width, b.height)) }
