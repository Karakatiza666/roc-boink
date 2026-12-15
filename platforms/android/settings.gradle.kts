// The Android app of the Boink host (experiments/skip-cross-compile PLAN.md A7, A8): :app is host/app.
pluginManagement { repositories { google(); mavenCentral(); gradlePluginPortal() } }
dependencyResolutionManagement { repositories { google(); mavenCentral() } }
rootProject.name = "BoinkAndroid"
include(":app")
project(":app").projectDir = file("host/app")
