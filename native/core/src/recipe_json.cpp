#include "core_internal.hpp"

#include <algorithm>
#include <cmath>
#include <initializer_list>
#include <locale>
#include <map>
#include <sstream>
#include <variant>

namespace {
struct JSON {
    using Array = std::vector<JSON>;
    using Object = std::map<std::string, JSON, std::less<>>;
    std::variant<std::nullptr_t, bool, double, std::string, Array, Object> value;
};

[[noreturn]] void schema(const char *detail) { throw TGCoreError(TG_E_SCHEMA, detail); }

int hexValue(char value) {
    if (value >= '0' && value <= '9') return value - '0';
    if (value >= 'a' && value <= 'f') return value - 'a' + 10;
    if (value >= 'A' && value <= 'F') return value - 'A' + 10;
    return -1;
}

class Reader {
    std::string_view text;
    size_t pos = 0;

    void skipWhitespace() {
        while (pos < text.size() &&
               (text[pos] == ' ' || text[pos] == '\t' || text[pos] == '\r' || text[pos] == '\n')) {
            ++pos;
        }
    }

    bool consume(char ch) {
        if (pos < text.size() && text[pos] == ch) {
            ++pos;
            return true;
        }
        return false;
    }

    void require(char ch) {
        if (!consume(ch)) schema("Invalid JSON delimiter");
    }

    void literal(std::string_view expected) {
        if (!text.substr(pos).starts_with(expected)) schema("Invalid JSON literal");
        pos += expected.size();
    }

    std::string string() {
        require('"');
        std::string value;
        while (pos < text.size()) {
            char ch = text[pos++];
            if (ch == '"') return value;
            if (static_cast<unsigned char>(ch) < 0x20 || static_cast<unsigned char>(ch) >= 0x80) {
                schema("Unsupported character in recipe JSON string");
            }
            if (ch == '\\') {
                if (pos == text.size()) schema("Truncated JSON escape");
                char escape = text[pos++];
                switch (escape) {
                    case '"': case '\\': case '/': ch = escape; break;
                    case 'b': ch = '\b'; break;
                    case 'f': ch = '\f'; break;
                    case 'n': ch = '\n'; break;
                    case 'r': ch = '\r'; break;
                    case 't': ch = '\t'; break;
                    case 'u': {
                        if (text.size() - pos < 4) schema("Truncated Unicode escape");
                        unsigned scalar = 0;
                        for (unsigned count = 0; count < 4; ++count) {
                            int digit = hexValue(text[pos++]);
                            if (digit < 0) schema("Invalid Unicode escape");
                            scalar = scalar * 16 + static_cast<unsigned>(digit);
                        }
                        if (scalar > 0x7f) schema("Unsupported Unicode string in recipe");
                        ch = static_cast<char>(scalar);
                        break;
                    }
                    default: schema("Invalid JSON escape");
                }
            }
            value.push_back(ch);
        }
        schema("Unterminated JSON string");
    }

    static bool digit(char ch) { return ch >= '0' && ch <= '9'; }

    void digits() {
        if (pos >= text.size() || !digit(text[pos])) schema("Missing JSON numeric digits");
        while (pos < text.size() && digit(text[pos])) ++pos;
    }

    double number() {
        size_t start = pos;
        consume('-');
        if (!consume('0')) digits();
        if (consume('.')) digits();
        if (consume('e') || consume('E')) {
            if (!consume('+')) consume('-');
            digits();
        }
        if (pos - start > 128) schema("JSON number token is too long");
        std::istringstream stream(std::string(text.substr(start, pos - start)));
        stream.imbue(std::locale::classic());
        double value;
        if (!(stream >> value) || !stream.eof() || !std::isfinite(value)) schema("Invalid finite number");
        return value;
    }

    JSON::Array array(unsigned depth) {
        JSON::Array values;
        skipWhitespace();
        if (consume(']')) return values;
        do {
            values.push_back(readValue(depth + 1));
            skipWhitespace();
            if (consume(']')) return values;
            require(',');
        } while (true);
    }

    JSON::Object object(unsigned depth) {
        JSON::Object values;
        skipWhitespace();
        if (consume('}')) return values;
        do {
            skipWhitespace();
            std::string key = string();
            skipWhitespace();
            require(':');
            if (!values.emplace(std::move(key), readValue(depth + 1)).second) {
                schema("Duplicate JSON key");
            }
            skipWhitespace();
            if (consume('}')) return values;
            require(',');
        } while (true);
    }

    JSON readValue(unsigned depth) {
        if (depth > 24) schema("Recipe JSON nesting limit exceeded");
        skipWhitespace();
        if (pos >= text.size()) schema("Truncated recipe JSON");
        switch (text[pos]) {
            case '{': ++pos; return {object(depth)};
            case '[': ++pos; return {array(depth)};
            case '"': return {string()};
            case 't': literal("true"); return {true};
            case 'f': literal("false"); return {false};
            case 'n': literal("null"); return {nullptr};
            default: return {number()};
        }
    }

public:
    explicit Reader(std::string_view input) : text(input) {}

    JSON read() {
        JSON root = readValue(0);
        skipWhitespace();
        if (pos != text.size()) schema("Trailing recipe JSON input");
        return root;
    }
};

template <typename ValueType>
const ValueType &as(const JSON &json, const char *detail) {
    const auto *value = std::get_if<ValueType>(&json.value);
    if (!value) schema(detail);
    return *value;
}

const JSON::Object &object(const JSON &json, std::initializer_list<std::string_view> keys) {
    const auto &obj = as<JSON::Object>(json, "Expected recipe JSON object");
    if (obj.size() != keys.size()) schema("Missing or unknown recipe JSON field");
    for (auto key : keys) {
        if (!obj.contains(key)) schema("Missing or unknown recipe JSON field");
    }
    return obj;
}

const std::string &string(const JSON &json) {
    return as<std::string>(json, "Expected recipe string");
}

const JSON::Array &array(const JSON &json) {
    return as<JSON::Array>(json, "Expected recipe array");
}

double bound(const JSON &json, double minimum, double maximum) {
    double value = as<double>(json, "Expected finite recipe number");
    if (value < minimum || value > maximum) schema("Recipe parameter outside supported bounds");
    return value;
}

template <size_t Count>
std::array<double, Count> numbers(const JSON &json, double minimum, double maximum) {
    const auto &input = array(json);
    if (input.size() != Count) schema("Invalid recipe vector length");
    std::array<double, Count> values{};
    for (size_t i = 0; i < Count; ++i) values[i] = bound(input[i], minimum, maximum);
    return values;
}

void uuidV7(const JSON &json) {
    const auto &value = string(json);
    if (value.size() != 36 || value[14] != '7' ||
        std::string_view("89abAB").find(value[19]) == std::string_view::npos) {
        schema("Expected UUIDv7");
    }
    for (size_t i = 0; i < value.size(); ++i) {
        bool separator = i == 8 || i == 13 || i == 18 || i == 23;
        if (separator ? value[i] != '-' : hexValue(value[i]) < 0) schema("Expected UUIDv7");
    }
}

TGProfile profile(const JSON &json) {
    TGProfile value;
    if (!tg_parse_file_profile(string(json), value)) {
        throw TGCoreError(TG_E_COLOR_PROFILE_UNKNOWN, "Unknown encoded profile");
    }
    return value;
}

const JSON::Object &operation(const JSON &json, std::string_view id,
                              std::initializer_list<std::string_view> fields) {
    const auto &entry = object(json, {"op_id", "params"});
    if (string(entry.at("op_id")) != id) schema("Unexpected or out-of-order operation");
    return object(entry.at("params"), fields);
}

TGOps operations(const JSON &json) {
    const auto &ops = array(json);
    if (ops.size() != 6) schema("Expected exactly six grade operations");
    TGOps value;
    value.exposure = bound(operation(ops[0], "exposure", {"ev"}).at("ev"), -4, 4);
    const auto &balance = operation(ops[1], "balance", {"warmth", "tint"});
    value.warmth = bound(balance.at("warmth"), -1, 1);
    value.tint = bound(balance.at("tint"), -1, 1);
    value.contrast = bound(operation(ops[2], "contrast", {"amount"}).at("amount"), 0.5, 1.5);
    value.curve = numbers<5>(operation(ops[3], "curve", {"y"}).at("y"), 0, 1);
    if (!std::is_sorted(value.curve.begin(), value.curve.end())) schema("Tone curve must be monotone");
    const auto &split = operation(ops[4], "split_tone", {"shadow_rgb", "highlight_rgb"});
    value.shadow = numbers<3>(split.at("shadow_rgb"), -0.1, 0.1);
    value.highlight = numbers<3>(split.at("highlight_rgb"), -0.1, 0.1);
    value.saturation = bound(operation(ops[5], "saturation", {"amount"}).at("amount"), 0, 2);
    return value;
}
}

bool tg_valid_sha256(std::string_view digest) {
    return digest.size() == 64 && std::all_of(digest.begin(), digest.end(), [](char c) {
        return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f');
    });
}

bool tg_parse_file_profile(std::string_view value, TGProfile &profile) {
    if (value == "srgb_display_v1") profile = TG_PROFILE_SRGB;
    else if (value == "rec709_bt1886_zero_black_v1") profile = TG_PROFILE_REC709;
    else return false;
    return true;
}

TGOps tg_parse_operations(const uint8_t *json, size_t length) {
    if (length == 0 || length > 4096) schema("Invalid OpsV1 JSON length");
    return operations(Reader({reinterpret_cast<const char *>(json), length}).read());
}

TGCompiledRecipe tg_parse_recipe(std::string_view json) {
    if (json.empty() || json.size() > 8 * 1024 * 1024) schema("Invalid recipe JSON length");
    JSON root = Reader(json).read();
    const auto &fields = object(root, {"schema_version", "engine_version", "source_asset_id",
        "clip_instance_id", "input_profile_id", "working_space_id", "output_profile_id",
        "global_ops", "global_keyframes", "global_lut", "local_layers", "appearance_locks"});
    if (string(fields.at("schema_version")) != "1.0.0" ||
        string(fields.at("engine_version")) != "tg-color-1") {
        throw TGCoreError(TG_E_VERSION, "Unsupported recipe or engine version");
    }
    uuidV7(fields.at("source_asset_id"));
    uuidV7(fields.at("clip_instance_id"));
    if (string(fields.at("working_space_id")) != "linear_rec709_d65") {
        throw TGCoreError(TG_E_COLOR_PROFILE_UNKNOWN, "Unknown working space");
    }
    if (!array(fields.at("global_keyframes")).empty() || !array(fields.at("local_layers")).empty() ||
        !array(fields.at("appearance_locks")).empty()) {
        throw TGCoreError(TG_E_OUT_OF_SCOPE, "This renderer supports static global still grades");
    }

    TGCompiledRecipe recipe;
    recipe.inputProfile = profile(fields.at("input_profile_id"));
    recipe.outputProfile = profile(fields.at("output_profile_id"));
    recipe.ops = operations(fields.at("global_ops"));
    const auto &lutValue = fields.at("global_lut");
    if (!std::holds_alternative<std::nullptr_t>(lutValue.value)) {
        const auto &lut = object(lutValue, {"sha256", "size", "strength", "input_domain"});
        recipe.lutDigest = string(lut.at("sha256"));
        if (!tg_valid_sha256(recipe.lutDigest)) schema("Invalid LUT manifest digest");
        double size = bound(lut.at("size"), 17, 65);
        if (size != 17 && size != 33 && size != 65) schema("Unsupported LUT grid size");
        recipe.lutSize = static_cast<unsigned>(size);
        recipe.lutStrength = bound(lut.at("strength"), 0, 1);
        if (string(lut.at("input_domain")) != "srgb_encoded_v1") schema("Unsupported LUT domain");
    }
    return recipe;
}
