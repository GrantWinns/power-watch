.PHONY: check archive ship

check:
	zsh ./build.sh --check

# A portable local build even on Macs where creating a disk image is restricted.
archive: check
	mkdir -p dist
	ditto -c -k --keepParent "build/Power Watch.app" build/PowerWatch.zip
	ditto -x -k build/PowerWatch.zip build/unpacked
	codesign --verify --deep --strict "build/unpacked/Power Watch.app"
	mv build/PowerWatch.zip "dist/PowerWatch-$$(cat VERSION).zip"
	shasum -a 256 "dist/PowerWatch-$$(cat VERSION).zip"

# Test exactly the commit being pushed. Leave staging and commits to the author.
ship:
	@set -eu; \
	branch=$$(git symbolic-ref --short HEAD); \
	case "$$branch" in codex/?*) ;; *) echo "Use a codex/ review branch for make ship." >&2; exit 1;; esac; \
	test -z "$$(git status --porcelain)" || { echo "Commit your changes before shipping." >&2; exit 1; }; \
	commit=$$(git rev-parse HEAD); \
	zsh ./build.sh --check; \
	test "$$(git symbolic-ref --short HEAD)" = "$$branch" && test "$$(git rev-parse HEAD)" = "$$commit" && \
	test -z "$$(git status --porcelain)" || { echo "Checkout changed during tests. Run make ship again." >&2; exit 1; }; \
	git push origin "$$commit:refs/heads/$$branch"; \
	test "$$(git ls-remote --heads origin "refs/heads/$$branch" | cut -f1)" = "$$commit" || \
	{ echo "Could not confirm the remote commit." >&2; exit 1; }; \
	git branch --set-upstream-to="origin/$$branch" "$$branch"; \
	echo "Verified $$commit on origin/$$branch"
