.PHONY: run demo test app install build cli clean

run:          ## run post from source (your accounts)
	swift run $$(./scripts/sdk-flags.sh) Post

demo:         ## run post with two made-up accounts, offline
	swift run $$(./scripts/sdk-flags.sh) Post --demo

test:         ## PostKit (parsing, building, privacy filters) and the app on made-up accounts
	swift test

app:          ## build build/post.app (needed for notifications and as a mailto: handler)
	./scripts/build-app.sh

install: app  ## copy post.app into /Applications
	rm -rf /Applications/post.app
	cp -R build/post.app /Applications/post.app

build: app   ## quit post, install the new build into /Applications and open it
	-osascript -e 'quit app "post"'
	@# quit returns before post has exited; opening it then fails with -600. Wait (up to 10 s).
	@for i in $$(seq 50); do pgrep -f /Applications/post.app/Contents/MacOS/Post >/dev/null || break; sleep 0.2; done
	@# Still open: it has mail it couldn't send or save, and is asking about it. Don't replace it underneath.
	@if pgrep -f /Applications/post.app/Contents/MacOS/Post >/dev/null; then echo "post is still open (unsaved mail?). Quit it, then run make build again." >&2; exit 1; fi
	rm -rf /Applications/post.app
	cp -R build/post.app /Applications/post.app
	@# macOS can take a moment longer to forget the old copy, and open fails with -600 until it has. Try for 5 s.
	@for i in $$(seq 9); do open /Applications/post.app 2>/dev/null && exit 0; sleep 0.5; done; open /Applications/post.app

cli: app      ## put the post command on your PATH (~/.local/bin/post → the app)
	mkdir -p $(HOME)/.local/bin
	ln -sf "$(CURDIR)/build/post.app/Contents/MacOS/Post" $(HOME)/.local/bin/post
	@echo "linked ~/.local/bin/post. Try: post config show"

clean:
	rm -rf .build build
