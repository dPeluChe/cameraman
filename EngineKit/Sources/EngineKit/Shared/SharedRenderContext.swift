import CoreImage
import Metal

/// One Core Image context for every renderer. A context owns GPU resources and caches; one per compositor or per
/// GIF frame multiplied both. Intermediates aren't cached: frames never repeat, so the cache only held memory.
public enum SharedRenderContext {
    public static let context: CIContext = {
        let options: [CIContextOption: Any] = [.cacheIntermediates: false, .useSoftwareRenderer: false]
        if let device = MTLCreateSystemDefaultDevice() {
            return CIContext(mtlDevice: device, options: options)
        }
        return CIContext(options: options)
    }()
}
