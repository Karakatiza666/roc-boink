// The JVM part of the Android host (experiments/skip-cross-compile PLAN.md A7): wire, mirror, turns, JNI object.
pluginManagement { repositories { mavenCentral(); gradlePluginPortal(); google() } }
dependencyResolutionManagement { repositories { google(); mavenCentral() } }
rootProject.name = "boink-host-core"
