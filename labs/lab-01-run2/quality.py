# quality.py <model> <prompts.jsonl> <out.jsonl>
# Sends each prompt once (temperature 0), saves the answers and scores the ones with a fixed check.
import json, re, sys, time, urllib.request
from concurrent.futures import ThreadPoolExecutor

model, src, out = sys.argv[1:4]
prompts = [json.loads(l) for l in open(src)]

def ask(p):
    body = json.dumps({"model": model, "temperature": 0, "max_tokens": 400,
                       "messages": [{"role": "user", "content": p["prompt"]}]}).encode()
    req = urllib.request.Request("http://localhost:8000/v1/chat/completions", body, {"Content-Type": "application/json"})
    t = time.time()
    with urllib.request.urlopen(req, timeout=120) as r:
        d = json.load(r)
    return dict(p, answer=d["choices"][0]["message"]["content"], seconds=round(time.time() - t, 2),
                out_tokens=d["usage"]["completion_tokens"])

def score(r):
    a, e, c = r["answer"].strip(), r["expect"], r["check"]
    if c == "manual":
        return None
    if c == "number":
        m = re.findall(r"Answer:\s*\$?(-?[\d,]+(?:\.\d+)?)", a)
        return bool(m) and float(m[-1].replace(",", "")) == float(e)
    if c == "contains":
        return e in a.lower()
    if c == "exact":
        return a.strip(" .'\"").lower() == e
    if c == "one_word":
        w = a.strip(" .!").split()
        return len(w) == 1 and w[0].lower() == e
    if c == "three_bullets":
        lines = [l for l in a.splitlines() if l.strip()]
        return len(lines) == 3 and all(l.startswith("- ") for l in lines)
    if c == "upper_contains":
        return e in a and a == a.upper()
    if c == "starts":
        return a.lower().startswith(e)
    if c == "json_city":
        try:
            j = json.loads(a)
            return set(j) >= {"city", "country"} and e in str(j["city"]).lower()
        except ValueError:
            return False
    return False

with ThreadPoolExecutor(8) as ex:
    rows = list(ex.map(ask, prompts))
for r in rows:
    r["pass"] = score(r)
with open(out, "w") as f:
    for r in rows:
        f.write(json.dumps(r) + "\n")
auto = [r for r in rows if r["pass"] is not None]
print(f"quality: {sum(r['pass'] for r in auto)}/{len(auto)} auto checks passed, "
      f"{len(rows) - len(auto)} for side-by-side review; failed ids: {[r['id'] for r in auto if not r['pass']]}")
