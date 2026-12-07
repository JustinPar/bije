import Foundation
import ImageIO
import UniformTypeIdentifiers

/// An animated WebP rewritten as an animated GIF (#13), for the Photos library, which may refuse the WebP.
/// Every frame keeps its delay; the loop count is 0 (forever).
public enum AnimatedImageConverter {
    public static func gif(fromAnimatedWebP data: Data) -> Data? {
        guard let frames = AnimatedFrames(data: data), frames.count > 1 else { return nil }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, UTType.gif.identifier as CFString, frames.count, nil)
        else { return nil }
        let file = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary
        CGImageDestinationSetProperties(destination, file)
        for index in 0..<frames.count {
            guard let image = frames.image(at: index) else { return nil }
            let properties = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: frames.delays[index]]] as CFDictionary
            CGImageDestinationAddImage(destination, image, properties)
        }
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}
