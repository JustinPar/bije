package com.riento.bije.kit.net

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.contentOrNull
import kotlinx.serialization.json.doubleOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.io.File
import java.net.URLDecoder

/**
 * A request checked against the server's description, `contract/openapi.json` (generated from the server's code):
 * the route and its method exist, the query holds only declared parameters, of their type, a body goes only where the
 * route reads one, in a type it accepts, and fits its schema. Objects are read as closed: a field the server does not
 * know would be dropped without a word (serde ignores it), so it is a mistake here.
 */
class OpenApiOracle(private val spec: JsonObject) {
    companion object {
        private val METHODS = setOf("get", "put", "post", "delete", "patch")
        private val PART_NAME = Regex("""Content-Disposition: form-data; name="([^"]+)"""")

        /** The file named by the `bije.openapi` system property (kit/build.gradle.kts). */
        fun load(): OpenApiOracle =
            OpenApiOracle(Json.parseToJsonElement(File(System.getProperty("bije.openapi")).readText()).jsonObject)
    }

    private val paths = spec.getValue("paths").jsonObject
    private val schemas = spec["components"]?.jsonObject?.get("schemas")?.jsonObject ?: JsonObject(emptyMap())

    /** Every operation, as `METHOD /template`. */
    val operations: Set<String> = paths.flatMap { (path, item) ->
        item.jsonObject.keys.filter { it in METHODS }.map { "${it.uppercase()} $path" }
    }.toSet()

    /** [operation] (`METHOD /template`) when the route exists, and what is wrong with the request. */
    data class Verdict(val operation: String?, val problems: List<String>)

    fun check(
        method: String,
        encodedPath: String,
        query: List<Pair<String, String?>>,
        contentType: String?,
        body: ByteArray,
        authorized: Boolean,
    ): Verdict {
        val segments = encodedPath.trim('/').split('/').map { URLDecoder.decode(it.replace("+", "%2B"), "UTF-8") }
        // Like axum: a literal segment wins over a parameter.
        val template = paths.keys
            .filter { matches(it, segments) }
            .maxByOrNull { path -> path.trim('/').split('/').count { !it.startsWith("{") } }
            ?: return Verdict(null, listOf("$method $encodedPath: no such route"))
        val op = paths.getValue(template).jsonObject[method.lowercase()]?.jsonObject
            ?: return Verdict(null, listOf("$method $template: the route has no $method"))
        val name = "$method $template"
        val problems = mutableListOf<String>()
        val parameters = op["parameters"]?.jsonArray?.map { it.jsonObject }.orEmpty()

        // Path parameters: their values fit their schema.
        template.trim('/').split('/').zip(segments).filter { it.first.startsWith("{") }.forEach { (part, value) ->
            val declared = parameters.firstOrNull { it.string("in") == "path" && it.string("name") == part.trim('{', '}') }
            if (declared == null) {
                problems += "$name: path parameter $part is not described"
            } else {
                validate(declared.getValue("schema").jsonObject, text(value, declared), "$name path $part", problems)
            }
        }

        // Query: only declared names, the required ones present, each of its type.
        val declaredQuery = parameters.filter { it.string("in") == "query" }.associateBy { it.string("name")!! }
        for ((key, value) in query) {
            val declared = declaredQuery[key]
            if (declared == null) {
                problems += "$name: query parameter `$key` is not one the server reads"
            } else if (value != null) {
                validate(declared.getValue("schema").jsonObject, text(value, declared), "$name query $key", problems)
            }
        }
        declaredQuery.values.filter { it["required"]?.jsonPrimitive?.booleanOrNull == true }.forEach {
            if (query.none { (key, _) -> key == it.string("name") }) {
                problems += "$name: required query parameter `${it.string("name")}` missing"
            }
        }

        // Body.
        val requestBody = op["requestBody"]?.jsonObject
        val media = contentType?.substringBefore(';')?.trim()?.lowercase()
        when {
            body.isEmpty() -> {
                if (requestBody?.get("required")?.jsonPrimitive?.booleanOrNull == true) problems += "$name: the body is required"
            }
            requestBody == null -> problems += "$name: sends a body (${body.size} bytes) to a route that reads none"
            else -> {
                val content = requestBody.getValue("content").jsonObject
                val schema = media?.let { content[it] }?.jsonObject?.get("schema")?.jsonObject
                when {
                    schema == null -> problems += "$name: body of type $media, the route reads ${content.keys}"
                    media == "application/json" ->
                        validate(schema, Json.parseToJsonElement(body.decodeToString()), "$name body", problems)
                    media == "multipart/form-data" -> {
                        val fields = resolve(schema)
                        val names = PART_NAME.findAll(String(body, Charsets.ISO_8859_1)).map { it.groupValues[1] }.toList()
                        val known = fields["properties"]?.jsonObject?.keys.orEmpty()
                        names.filter { it !in known }.forEach { problems += "$name: form part `$it` is not one the server reads ($known)" }
                        fields["required"]?.jsonArray?.map { it.jsonPrimitive.content }?.filter { it !in names }
                            ?.forEach { problems += "$name: form part `$it` missing" }
                    }
                }
            }
        }

        // Authentication: a route that needs a token gets one.
        val security = (op["security"] ?: spec["security"])?.jsonArray
        val public = security == null || security.isEmpty() || security.any { it.jsonObject.isEmpty() }
        if (!public && !authorized) problems += "$name: needs a token, sent without one"
        return Verdict(name, problems)
    }

    private fun matches(template: String, segments: List<String>): Boolean {
        val parts = template.trim('/').split('/')
        return parts.size == segments.size && parts.zip(segments).all { (part, segment) -> part.startsWith("{") || part == segment }
    }

    private fun JsonObject.string(key: String) = this[key]?.jsonPrimitive?.contentOrNull

    /** A path or query value read as its schema's type would read it (`1` is a number for an integer parameter). */
    private fun text(value: String, parameter: JsonObject): JsonElement {
        val types = types(resolve(parameter.getValue("schema").jsonObject)).orEmpty()
        return when {
            ("integer" in types || "number" in types) && value.toDoubleOrNull() != null -> JsonPrimitive(value.toDouble())
            "boolean" in types && (value == "true" || value == "false") -> JsonPrimitive(value.toBoolean())
            else -> JsonPrimitive(value)
        }
    }

    private fun resolve(schema: JsonObject): JsonObject {
        val ref = schema["\$ref"]?.jsonPrimitive?.content ?: return schema
        return resolve(schemas.getValue(ref.removePrefix("#/components/schemas/")).jsonObject)
    }

    private fun types(schema: JsonObject): List<String>? = when (val type = schema["type"]) {
        null -> null
        is JsonArray -> type.map { it.jsonPrimitive.content }
        else -> listOf(type.jsonPrimitive.content)
    }

    /** What is wrong with [value] for [schema] (JSON Schema 2020-12, the keywords the server's description uses). */
    fun validate(schema: JsonObject, value: JsonElement, at: String, problems: MutableList<String>) {
        val s = resolve(schema)
        for (key in listOf("oneOf", "anyOf")) {
            val branches = s[key]?.jsonArray ?: continue
            val fits = branches.any { branch -> mutableListOf<String>().also { validate(branch.jsonObject, value, at, it) }.isEmpty() }
            if (!fits) problems += "$at: $value fits none of its $key"
            return
        }
        s["allOf"]?.jsonArray?.forEach { validate(it.jsonObject, value, at, problems) }
        types(s)?.let { allowed ->
            if (allowed.none { kindOf(it, value) }) {
                problems += "$at: $value is not ${allowed.joinToString(" or ")}"
                return
            }
        }
        s["enum"]?.jsonArray?.let { values -> if (value !in values) problems += "$at: $value is not one of $values" }
        if (value is JsonPrimitive && !value.isString) {
            value.doubleOrNull?.let { n ->
                s["minimum"]?.jsonPrimitive?.doubleOrNull?.let { if (n < it) problems += "$at: $n is below $it" }
                s["maximum"]?.jsonPrimitive?.doubleOrNull?.let { if (n > it) problems += "$at: $n is above $it" }
            }
        }
        when (value) {
            is JsonObject -> {
                val properties = s["properties"]?.jsonObject
                val additional = s["additionalProperties"]
                for ((key, field) in value) {
                    val property = properties?.get(key)?.jsonObject
                    when {
                        property != null -> validate(property, field, "$at.$key", problems)
                        additional is JsonObject -> validate(additional, field, "$at.$key", problems)
                        additional is JsonPrimitive && additional.booleanOrNull == true -> Unit
                        properties != null || additional != null -> problems += "$at.$key: not a field the server reads"
                    }
                }
                s["required"]?.jsonArray?.map { it.jsonPrimitive.content }?.filter { it !in value }
                    ?.forEach { problems += "$at.$it: required, missing" }
            }
            is JsonArray -> s["items"]?.jsonObject?.let { items -> value.forEachIndexed { i, item -> validate(items, item, "$at[$i]", problems) } }
            else -> Unit
        }
    }

    private fun kindOf(type: String, value: JsonElement): Boolean = when (type) {
        "null" -> value is JsonNull
        "object" -> value is JsonObject
        "array" -> value is JsonArray
        "string" -> value is JsonPrimitive && value.isString
        "boolean" -> value is JsonPrimitive && !value.isString && value.booleanOrNull != null
        "integer" -> value is JsonPrimitive && !value.isString && value.doubleOrNull?.let { it == Math.floor(it) } == true
        "number" -> value is JsonPrimitive && !value.isString && value.doubleOrNull != null
        else -> true
    }
}
