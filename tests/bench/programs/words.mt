import std/lists;

// Reads text, and prints the 10 most frequent words and how many different ones there are.
struct Word {
    String text;
    int count;
}

boolean before(ref Word a, ref Word b) {
    if (a.count != b.count) { return a.count > b.count; }
    return a.text < b.text;
}

void main() {
    String text = orStop(readAll(), "the input is not text");
    mut Map<String, int> counts = Map {};
    for (ref String line : split(ref text, "\n")) {
        for (ref String word : split(ref line, " ")) {
            if (word != "") {
                switch (mut ref counts[word]) {
                    case Some(n) -> { n += 1; }
                    case None -> { put(mut ref counts, copy(ref word), 1); }
                }
            }
        }
    }
    mut List<Word> words = [];
    for (String word : keys(ref counts)) {
        int count = orElse(get(ref counts, ref word), 0);
        add(mut ref words, Word { text: word, count: count });
    }
    lists.sortBy(mut ref words, before);
    for (int i = 0; i < 10 && i < words.length; i++) {
        print(words[i].text + " " + toString(words[i].count));
    }
    print(words.length);
}

Option<String> readAll() {
    switch (readInput()) {
        case Ok(text) -> { return Some(text); }
        case Fail(message) -> { return None; }
    }
}
