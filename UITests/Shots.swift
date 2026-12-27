import XCTest

final class Shots: XCTestCase {
  private func app(_ arguments: String...) -> XCUIApplication {
    let app = XCUIApplication()
    app.launchArguments = ["--sample-data"] + arguments
    app.launch()
    return app
  }
  private func shoot(_ name: String) throws {
    Thread.sleep(forTimeInterval: 2)
    let data = XCUIScreen.main.screenshot().pngRepresentation
    try data.write(to: URL(fileURLWithPath: "/tmp/out/\(name).png"))
  }
  func test1Today() throws {
    let app = app()
    XCTAssertTrue(app.staticTexts["Bean burritos"].waitForExistence(timeout: 60))
    try shoot("today")
    app.staticTexts["Bean burritos"].tap()
    XCTAssertTrue(app.staticTexts["Edit entry"].waitForExistence(timeout: 30))
    try shoot("edit")
    app.buttons["Cancel"].tap()
    app.buttons["Previous day"].tap()
    XCTAssertTrue(app.staticTexts["Yesterday"].waitForExistence(timeout: 30))
    try shoot("yesterday")
    app.buttons["Next day"].tap()
    app.staticTexts["All nutrition"].tap()
    XCTAssertTrue(app.staticTexts["Caffeine"].waitForExistence(timeout: 30))
    try shoot("all")
  }
  func test2Log() throws {
    let app = app()
    app.buttons["Log food"].tap()
    XCTAssertTrue(app.staticTexts["Saved foods"].waitForExistence(timeout: 30))
    try shoot("log")
    app.staticTexts["Rye bread"].firstMatch.tap()
    let servings = app.textFields["Servings"]
    XCTAssertTrue(servings.waitForExistence(timeout: 30))
    servings.tap()
    servings.typeText("/2")
    try shoot("form")
    app.buttons["Log"].tap()
    XCTAssertTrue(app.buttons["Log food"].waitForExistence(timeout: 30))
    try shoot("logged")
  }
  func test3Foods() throws {
    _ = app("--screen", "foods")
    try shoot("foods")
  }
  func test4Settings() throws {
    let app = app("--screen", "settings")
    try shoot("settings")
    app.staticTexts["Server"].firstMatch.tap()
    try shoot("server")
  }
}
