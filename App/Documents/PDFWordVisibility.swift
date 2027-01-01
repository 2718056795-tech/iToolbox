import PDFKit

/// CGPDFPage draws the page stream, not annotations. Reading the text layer
/// or that stream alone may reveal marks underneath an annotation. Never ask
/// the user to simply delete the annotation to make conversion work.
enum PDFWordVisibility {
    static func checkOverlays(_ page: PDFPage, index: Int) throws {
        let issue = DocumentIssue(
            "第 \(index + 1) 页含批注、表单、图层或动态内容。为避免导出被遮住的内容，请先提供已扁平化且核对过的副本。",
            "Page \(index + 1) has annotations, fields, layers or dynamic content. Use a checked, flattened copy to avoid exposing covered content.")
        guard try PDFTextVisibility.isUncovered(page) else { throw issue }
    }
}
