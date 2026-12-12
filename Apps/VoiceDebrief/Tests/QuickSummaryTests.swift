import Foundation
import Testing
@testable import VoiceDebrief

@Suite("Quick summary")
struct QuickSummaryTests {
    let english = """
    So I spoke to Maria Santos about the Lisbon warehouse today. The warehouse rent is going up to 4,500 euros a month from March. \
    We need to decide about the warehouse lease before Friday. I also want to remind the team that the delivery slipped by 3 days. \
    Maybe we should get lunch somewhere nice. The lease decision matters most because the warehouse costs are rising every year. \
    Please send the new rent figures to the accountant at 15:30 tomorrow.
    """

    let portuguese = """
    Falei hoje com o João Silva sobre o armazém em Lisboa. A renda do armazém vai subir para 4.500 euros por mês em março. \
    Precisamos de decidir sobre o contrato do armazém antes de sexta-feira. Também quero lembrar a equipa que a entrega atrasou 3 dias. \
    Talvez devêssemos almoçar algures. A decisão do contrato é a mais importante porque os custos do armazém sobem todos os anos. \
    Por favor envia os novos valores da renda ao contabilista amanhã às 15:30.
    """

    @Test func aShortNoteGetsNoSummary() {
        #expect(QuickSummary.make(from: "Buy milk and call Maria tomorrow at 3.", localeId: "en-GB") == nil)
    }

    @Test func englishPicksSentencesFromTheNoteItself() throws {
        let summary = try #require(QuickSummary.make(from: english, localeId: "en-GB"))
        #expect(!summary.sentences.isEmpty && summary.sentences.count <= 3)
        for sentence in summary.sentences { #expect(english.contains(sentence)) }
        #expect(!summary.sentences.contains { $0.contains("lunch") })
    }

    @Test func englishListsDatesAndNumbers() throws {
        let summary = try #require(QuickSummary.make(from: english, localeId: "en-GB"))
        #expect(summary.dates.contains { $0.lowercased() == "friday" })
        #expect(summary.dates.contains { $0.lowercased() == "tomorrow" })
        #expect(summary.numbers.contains { $0.hasPrefix("4,500") })
        #expect(summary.numbers.contains("15:30"))
    }

    @Test func portugueseListsDatesAndNumbers() throws {
        let summary = try #require(QuickSummary.make(from: portuguese, localeId: "pt-PT"))
        #expect(summary.dates.contains { $0.lowercased() == "hoje" })
        #expect(summary.dates.contains { $0.lowercased() == "sexta-feira" })
        #expect(summary.dates.contains { $0.lowercased() == "amanhã" })
        #expect(summary.numbers.contains { $0.hasPrefix("4.500") })
        #expect(summary.numbers.contains("15:30"))
    }

    @Test func portugueseSentencesComeFromTheNote() throws {
        let summary = try #require(QuickSummary.make(from: portuguese, localeId: "pt-PT"))
        #expect(!summary.sentences.isEmpty)
        for sentence in summary.sentences { #expect(portuguese.contains(sentence)) }
    }

    @Test func aDateIsNotAlsoANumber() {
        let found = QuickSummary.datesAndNumbers(in: "We meet on 12/03/2027 and it costs 20%.")
        #expect(found.dates == ["12/03/2027"])
        #expect(found.numbers == ["20%"])
    }

    @Test func summarySentencesStayInTheOrderTheyWereSaid() throws {
        let summary = try #require(QuickSummary.make(from: english, localeId: "en-GB"))
        let positions = summary.sentences.compactMap { english.range(of: $0)?.lowerBound }
        #expect(positions == positions.sorted())
    }
}
