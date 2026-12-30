"""Read only: extract Stage 2 constants from the fixed contract source."""
import ast, json, sys
from pathlib import Path

source = Path(sys.argv[1]).resolve()
tree = ast.parse(source.read_text())
values = {}
for node in tree.body:
    if isinstance(node, ast.Assign) and isinstance(node.targets[0], ast.Name) \
            and node.targets[0].id.startswith('STAGE2_'):
        values[node.targets[0].id] = ast.literal_eval(node.value)
print(json.dumps(values, indent=2, ensure_ascii=False))
