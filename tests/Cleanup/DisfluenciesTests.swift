import NarrariKit
import Testing

struct DisfluenciesTests {
    @Test(arguments: [
        ("Well, um, let's go over each one and uh fix it.", "Well, let's go over each one and fix it."),
        ("Um, but yeah. Uh actually things are good.", "But yeah. Actually things are good."),
        ("the same document as uh.", "the same document as."),
        ("Ummm I think uhh so.", "I think so."),
        ("Um, uh, so we go now.", "So we go now."),
        ("Um add the file to .gitignore today.", "Add the file to .gitignore today."),
        ("Um iPhone sales went up.", "iPhone sales went up."),
        ("Um. The plan is set.", "The plan is set."),
        ("The plan is set. Uh. We go.", "The plan is set. We go."),
        ("We go now. Um.", "We go now."),
        ("First part is done.\n\nUm.\nSecond part starts.", "First part is done.\n\nSecond part starts."),
        ("I think uh...", "I think..."),
        ("We like (uh) cake.", "We like cake."),
        ("Uh call foo() now.", "Call foo() now."),
        ("Item one.\n\n---\n\nItem two uh.\n\n👍", "Item one.\n\n---\n\nItem two.\n\n👍"),
        ("We start the review of the new release now. Um. Wir treffen uns um drei Uhr. And then we go over the open issues together.",
         "We start the review of the new release now. Wir treffen uns um drei Uhr. And then we go over the open issues together.")
    ])
    func takes_out_fillers_and_the_commas_around_them(heard: String, expected: String) {
        #expect(Disfluencies.removed(from: heard) == expected)
    }

    @Test(arguments: [
        ("the minimum minimum outtake", "the minimum outtake"),
        ("I'm even aiming aiming and asking", "I'm even aiming and asking"),
        ("so so it should be", "so it should be"),
        ("It's it's not like that", "It's not like that"),
        ("that as a as a document", "that as a document"),
        ("Start with start with what Peter said", "Start with what Peter said"),
        ("what are we what are we cutting", "what are we cutting"),
        ("go go go now", "go now"),
        ("ние трябва да ние трябва да го пратим", "ние трябва да го пратим"),
        ("I I like it", "I like it")
    ])
    func keeps_one_of_words_said_twice_in_a_row(heard: String, expected: String) {
        #expect(Disfluencies.removed(from: heard) == expected)
    }

    @Test(arguments: [
        "keep in mind that that is for the group",
        "she had had enough",
        "very very good, bye bye",
        "call 555 555 1234",
        "I liked it, it was good",
        "the end. The next part",
        "umbrella and uhura, the um-hum",
        "  indented line\nsecond line  ",
        "Да да, разбира се",
        "Бавно бавно стигнахме до края на пътя.",
        "да да да",
        "Не не.",
        "UM is a school in Michigan",
        "I gave her her keys and logged in in the corner",
        "What it is is a plan for Bora Bora Island",
        "Ich komme um drei Uhr, und die die Katze sah, ist weg.",
        "Eu tenho um carro e um uh barco.",
        "Nous nous sommes vus hier soir à la gare."
    ])
    func leaves_what_was_meant(heard: String) {
        #expect(Disfluencies.removed(from: heard) == heard)
    }

    @Test func leaves_a_german_sentence_alone_and_cleans_the_english_ones_around_it() {
        let heard = "So so we meet at the office tomorrow and go over the the plan together. "
            + "Wir treffen uns um drei Uhr. Um, see you there, and bring the laptop."

        #expect(Disfluencies.removed(from: heard) == "So we meet at the office tomorrow and go over the plan together. "
            + "Wir treffen uns um drei Uhr. See you there, and bring the laptop.")
    }

    @Test func keeps_line_breaks() {
        #expect(Disfluencies.removed(from: "First uh line\nthe the second") == "First line\nthe second")
    }
}
