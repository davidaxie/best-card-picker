import Foundation

/// URLs of the bundled copies of the shared data/ files.
public enum BundledData {
    public static var cardsURL: URL? { Bundle.module.url(forResource: "cards", withExtension: "json") }
    public static var categoriesURL: URL? { Bundle.module.url(forResource: "categories", withExtension: "json") }
    public static var merchantsURL: URL? { Bundle.module.url(forResource: "merchants", withExtension: "json") }
    public static var catalogURL: URL? { Bundle.module.url(forResource: "catalog", withExtension: "json") }
}
