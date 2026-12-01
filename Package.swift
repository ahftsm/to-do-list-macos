// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "ToDoList",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "ToDoList", targets: ["ToDoList"])],
    targets: [
        .executableTarget(name: "ToDoList"),
        .testTarget(name: "ToDoListTests", dependencies: ["ToDoList"])
    ]
)
