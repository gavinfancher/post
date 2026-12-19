.PHONY: run demo test app install cli clean

run:          ## run post from source (your accounts)
	swift run Post

demo:         ## run post with two made-up accounts, offline
	swift run Post --demo

test:         ## PostKit tests: parsing, building, the privacy filters
	swift test

app:          ## build build/post.app (needed for notifications and as a mailto: handler)
	./scripts/build-app.sh

install: app  ## copy post.app into /Applications
	rm -rf /Applications/post.app
	cp -R build/post.app /Applications/post.app

cli: app      ## put the post command on your PATH (~/.local/bin/post → the app)
	mkdir -p $(HOME)/.local/bin
	ln -sf "$(CURDIR)/build/post.app/Contents/MacOS/Post" $(HOME)/.local/bin/post
	@echo "linked ~/.local/bin/post. Try: post config show"

clean:
	rm -rf .build build
