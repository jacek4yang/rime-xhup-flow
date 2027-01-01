"""Small, lossless edits of the Rime settings owned by the installer."""

import re

import yaml
from yaml.nodes import MappingNode, ScalarNode, SequenceNode

SCHEME = "xhup_flow"
OLD_IDS = {"xhup_flow_static", "xhup_four_key", "xhup_fullcode"}
V3 = (
    "ascii_mode",
    "ascii_punct",
    "full_shape",
    "quick_hint",
    "debug_candidate_annotations",
    "context_ranker",
    "user_memory",
)
V1 = V3[:4]
V2 = V1 + ("joint_decoder",) + V3[4:]
SWITCHES = V3 + ("neural_ranker",)


class Conflict(ValueError):
    """Stop before replacing ambiguous input."""


def compose(text):
    try:
        if any(
            isinstance(token, (yaml.tokens.AnchorToken, yaml.tokens.AliasToken))
            for token in yaml.scan(text, Loader=yaml.BaseLoader)
        ):
            raise Conflict("YAML references require manual review")
        return yaml.compose(text, Loader=yaml.BaseLoader)
    except yaml.YAMLError:
        raise Conflict("Invalid YAML. Check indentation and duplicate keys.") from None


def fields(node):
    if node is None:
        return {}
    if not isinstance(node, MappingNode):
        raise Conflict("Expected a YAML mapping")
    result = {}
    for key, value in node.value:
        if not isinstance(key, ScalarNode) or key.value in result or key.value == "<<":
            raise Conflict("Ambiguous or repeated YAML key")
        result[key.value] = value
    return result


def get(root, path):
    for item in path:
        root = fields(root).get(item)
    return root


def scalar(value):
    if not isinstance(value, ScalarNode):
        raise Conflict("Expected a single value")
    return value.value


def change(text, node, replacement):
    return text[: node.start_mark.index] + replacement + text[node.end_mark.index :]


def insert(text, node, item):
    if node is None:
        if "..." in text:
            raise Conflict("Use a single YAML document")
        return text + ("\n" if text and not text.endswith("\n") else "") + item + "\n"
    if not isinstance(node, (MappingNode, SequenceNode)):
        raise Conflict("Expected a list or mapping")
    if node.flow_style:
        pos = node.end_mark.index - 1
        prefix = ", " if node.value and not text[:pos].rstrip().endswith(",") else ""
        return text[:pos] + prefix + item + text[pos:]
    # Insert a line at the same indentation, leaving siblings and comments alone.
    pos = node.end_mark.index
    if node.end_mark.column and text[pos - node.end_mark.column : pos].isspace():
        pos -= node.end_mark.column
    prefix = "\n" if pos and text[pos - 1] != "\n" else ""
    entry = ("- " if isinstance(node, SequenceNode) else "") + item
    return (
        text[:pos] + prefix + " " * node.start_mark.column + entry + "\n" + text[pos:]
    )


def remove_item(text, node, index):
    sequence = isinstance(node, SequenceNode)
    items = [(i, i) for i in node.value] if sequence else node.value
    if len(items) == 1:
        literal = "[]" if sequence else "{}"
        return change(
            text,
            node,
            literal + ("" if node.flow_style else "\n" + " " * node.end_mark.column),
        )
    start, end = items[index]
    if node.flow_style:
        a, b = start.start_mark.index, end.end_mark.index
        if index + 1 < len(items):
            b = items[index + 1][0].start_mark.index
        else:
            a = items[index - 1][1].end_mark.index
        return text[:a] + text[b:]
    a = start.start_mark.index - start.start_mark.column
    b = end.end_mark.index
    if b > 0 and text[b - end.end_mark.column : b].strip():
        b = text.find("\n", b)
        b = len(text) if b == -1 else b + 1
    else:
        b -= end.end_mark.column
    return text[:a] + text[b:]


def set_value(text, path, literal):
    """Set/delete a scalar or insert a new flow-style subtree."""
    node = compose(text)
    for i, name in enumerate(path):
        children = fields(node)
        if name not in children:
            if literal is None:
                return text
            for parent in reversed(path[i + 1 :]):
                literal = "{" + parent + ": " + literal + "}"
            return insert(text, node, name + ": " + literal)
        if i == len(path) - 1:
            if literal is None:
                return remove_item(text, node, list(children).index(name))
            return change(text, children[name], literal)
        node = children[name]


def merge_list(text, *, remove=False):
    """Preserve the user's schema order and implicit defaults."""
    patch = get(compose(text), ["patch"])
    names = [name for name in fields(patch) if name.split("/")[0] == "schema_list"]
    if any(name not in ("schema_list", "schema_list/+") for name in names):
        raise Conflict("Review schema_list index patches before installing")
    if len(names) > 1:
        raise Conflict("Multiple schema_list patches need review")
    if not names:
        return (
            text
            if remove
            else set_value(text, ["patch", "schema_list/+"], "[{schema: xhup_flow}]")
        )
    path = ["patch", names[0]]
    node = get(compose(text), path)
    if not isinstance(node, SequenceNode):
        raise Conflict("Expected a schema_list sequence")
    matches = []
    for index, item in enumerate(node.value):
        value = fields(item)
        if "schema" not in value:
            raise Conflict("Indirect schema list entry needs review")
        if scalar(value["schema"]) in OLD_IDS | {SCHEME}:
            if len(value) > 1:
                raise Conflict("Review extra attributes on the existing XHUP scheme")
            matches.append(index)
    if not matches:
        return text if remove else insert(text, node, "{schema: xhup_flow}")
    if remove and len(matches) == len(node.value):
        return set_value(text, path, None)
    for index in reversed(matches if remove else matches[1:]):
        text = remove_item(text, get(compose(text), path), index)
    if remove:
        return text
    first = fields(get(compose(text), path).value[matches[0]])["schema"]
    return text if scalar(first) == SCHEME else change(text, first, SCHEME)


def migrate(text, previous_schema):
    """Resolve positional reset edits by the switch names in the prior package."""
    old = get(compose(previous_schema), ["switches"]) if previous_schema else None
    names = (
        tuple(scalar(fields(i).get("name")) for i in old.value)
        if isinstance(old, SequenceNode)
        else ()
    )
    updates = []
    for key, value in fields(get(compose(text), ["patch"])).items():
        if key in ("flow/ranking_policy", "flow/mixed_search"):
            if scalar(value) not in (
                "joint-confidence-v1",
                "native-prefix-v1",
                "frontier",
                "exhaustive",
            ):
                raise Conflict("Review the previous ranking policy")
            updates.append((key, None))
            continue
        if key in (
            "joint_decoder",
            "flow/joint_decoder",
            "flow/enable_joint_decoder",
            "flow/enable_mixed_words",
            "flow_lookup/enable_compiled_index",
        ):
            if scalar(value).lower() not in ("true", "false", "1", "0"):
                raise Conflict("Unknown legacy decoder value")
            updates.append((key, None))
            continue
        if key.split("/")[0] in (
            "engine",
            "__patch",
            "flow_aliases",
            "flow_lookup",
            "flow_readonly",
        ):
            raise Conflict("Review engine and dictionary patches before installing")
        if key.split("/")[0] != "switches":
            continue
        match = re.fullmatch(r"switches/@([0-9]+)/reset", key)
        if (
            not match
            or names not in (SWITCHES, V1, V2, V3)
            or scalar(value) not in ("0", "1")
        ):
            raise Conflict(
                "Cannot identify previous switch layout. Restore the original schema and retry."
            )
        index = int(match[1])
        if index >= len(names):
            raise Conflict("Unknown switch position")
        name = names[index]
        if name == "joint_decoder":
            updates.append((key, None))
        elif SWITCHES.index(name) != index:
            updates.append((key, f"switches/@{SWITCHES.index(name)}/reset"))
    for key, replacement in sorted(updates):
        node = get(compose(text), ["patch"])
        names = list(fields(node))
        if replacement is None:
            text = remove_item(text, node, names.index(key))
        elif replacement in names:
            raise Conflict("Overlapping switch overrides")
        else:
            text = change(text, node.value[names.index(key)][0], replacement)
    return text


def select(text, schema=SCHEME):
    for path in (
        ["var", "option", "joint_decoder"],
        ["var", "joint_decoder"],
        ["option", "joint_decoder"],
    ):
        text = set_value(text, path, None)
    return set_value(text, ["var", "previously_selected_schema"], schema)
