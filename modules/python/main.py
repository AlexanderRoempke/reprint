"""Student module: JSON in, JSON out. No platform imports or database access."""
import json
import sys

def execute(data):
    values = data["values"]
    if not isinstance(values, list) or not 1 <= len(values) <= 1000 or any(type(v) not in (int, float) or abs(v) > 1e100 for v in values):
        raise ValueError("values must contain 1..1000 bounded numbers")
    return {"mean": sum(v / len(values) for v in values), "count": len(values)}

if __name__ == "__main__":
    request = json.load(sys.stdin)
    if request.get("version") != 1:
        raise ValueError("Unsupported protocol")
    print(json.dumps({"version": 1, "output": execute(request["input"])}, allow_nan=False))
