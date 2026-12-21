import os
import re
import subprocess


def lines(*args):
    return subprocess.check_output(args, encoding="utf-8").splitlines()


def version(tag):
    return tuple(map(int, tag[1:].split(".")))


repo = os.environ["GITHUB_REPOSITORY"]
tag = os.environ["RELEASE_TAG"]
sha = os.environ["GITHUB_SHA"]
published = set(lines(
    "gh", "api", "--paginate", f"repos/{repo}/releases?per_page=100",
    "--jq", ".[] | select(.draft == false and .prerelease == false) | .tag_name",
))
previous = max(
    (ref for ref in lines("git", "tag", "--merged", sha)
     if ref in published and re.fullmatch(r"v[0-9]+\.[0-9]+\.[0-9]+", ref) and version(ref) < version(tag)),
    key=version, default=None,
)
revisions = f"{previous}..{sha}" if previous else sha

categories = {"feat": "新功能", "fix": "问题修复", "perf": "性能优化"}
groups = {title: [] for title in [*categories.values(), "其他改进"]}
seen = set()
for subject in lines("git", "log", "--no-merges", "--reverse", "--format=%s", revisions):
    match = re.match(r"^([a-z]+)(?:\([^)]+\))?!?[:：]\s*(.+)$", subject)
    kind, title = match.groups() if match else ("", subject)
    if kind in {"build", "chore", "ci", "docs", "style", "test"}:
        continue
    title = re.sub(r"\s*\(#\d+\)$", "", title).strip()
    if not re.search(r"[\u3400-\u9fff]", title):
        continue
    if not title.endswith(("。", "！", "？", "…")):
        title += "。"
    if title not in seen:
        seen.add(title)
        groups[categories.get(kind, "其他改进")].append(title)

print("## 更新内容\n")
for heading, items in groups.items():
    if items:
        print(f"### {heading}\n")
        for item in items:
            print(f"- {item}")
        print()
if not seen:
    print("本版未提供单独的更新说明，请查看完整变更。\n")

print("## 安装说明\n")
print("适用于 macOS 14 及以上版本，支持 Apple Silicon 和 Intel。应用采用本地签名，未经 Apple 公证。请在安装前核对 SHA-256。\n")
path = f"compare/{previous}...{tag}" if previous else f"commits/{tag}"
print(f"[查看完整变更](https://github.com/{repo}/{path})")
