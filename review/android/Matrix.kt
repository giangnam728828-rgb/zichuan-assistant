package io.github.ccch1mneyyy.dsh_app.pet

import io.github.ccch1mneyyy.dsh_app.phone.Json
import org.junit.runner.JUnitCore
import java.io.File

private fun show(code: Int) = "U+%04X".format(code)

fun main(args: Array<String>) {
    val mode = args[0]
    val oracle = Json.parse(File(args[1]).readText()) as Map<*, *>
    val template = Json.parse(File(args[2]).readText()) as Map<*, *>
    val cases = oracle["cases"] as List<*>
    val diff = mutableListOf<String>()
    for (row in cases) {
        row as Map<*, *>
        val map = template.toMutableMap()
        map["id"] = row["id"]
        if (row["name"] == null) map.remove("name") else map["name"] = row["name"]
        val pack = PetPack.parse(Json.write(map))
        check(pack.id == row["id"] && pack.name == (row["name"] ?: pack.id))
        check(PetPush.fromMap(mapOf("packId" to pack.id), 1L).packId == pack.id)
        val actual = overlayPetName(pack.id, pack.name, row["mascot"] as String, row["imported"] as String)
        if (actual != row["expected"]) {
            val repr = pack.name.map { show(it.code) }.joinToString(",")
            diff += "${row["lang"]} ${pack.id} $repr -> expected ${row["expected"]}"
        }
    }
    val dart = (oracle["trim"] as List<*>).map { (it as Number).toInt() }.toSet()
    val kotlin = (0..65535).filter { overlayPetName("user-test", it.toChar().toString(), "mascot", "fallback") == "fallback" }.toSet()
    println("Real pack parser + PetPush.fromMap + overlayPetName: ${cases.size} Dart comparisons; mismatches=${diff.size}")
    diff.forEach { println("Mismatch: $it") }
    println("Single UTF-16 code units=65536; fallback in Dart only: ${(dart-kotlin).map(::show)}; in Kotlin only: ${(kotlin-dart).map(::show)}")
    val types = listOf(BuiltInMascotTest::class.java, PetPackTest::class.java, PetPushTest::class.java,
        OverlayMachineTest::class.java, PetVisualFixturesTest::class.java)
    val failures = mutableListOf<String>()
    var total = 0
    for (type in types) {
        val result = JUnitCore.runClasses(type)
        println("JUnit ${type.simpleName} run=${result.runCount}, failed=${result.failureCount}, ignored=${result.ignoreCount}, assumption failures=${result.assumptionFailureCount}")
        check(result.runCount > 0 && result.ignoreCount == 0 && result.assumptionFailureCount == 0)
        for (failure in result.failures) {
            failures += failure.description.methodName
            println(failure.trace)
        }
        total += result.runCount
    }
    println("JUnit total=$total, failed=${failures.size}; mode=$mode")
    if (mode == "after") {
        check(diff.isEmpty() && kotlin == dart)
        check(failures.isEmpty())
    } else {
        check(diff.size == 20 && dart - kotlin == setOf(0x85, 0xFEFF) && kotlin - dart == (0x1C..0x1F).toSet())
        if (mode == "red") check(failures == listOf("overlayTrimsImportedLabelsLikeDart")) else check(failures.isEmpty())
    }
    println(if (mode == "after") "PASS: isolated JVM contract and JUnit" else "Reproduced pre-fix mismatch, not a green final run")
}
