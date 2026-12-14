extends Node

# Used for random name generation of citizens

const FIRST_NAMES = [
	"Aristotle", "Chanakya", "Cicero", "Confucius", "Mencius", "Plato", "Socrates",
	"Dante", "Averroes", "Thomas","Ibn", "John of", "Maimonides", "Muhammad", "Jeremy",
	"Edmund", "Benjamin", "Hugo", "Thomas", "Immanuel", "Jane", "John", "Niccolo", "James",
	"John", "Thomas", "Montesquieu", "Samuel von", "Adam", "Jean-Jacques", "Muhammad",
	"Hayk", "Mikhail", "Frederic", "Samuel", "Juan", "Emile", "Friedrich", "Julius",
	"Rene", "William", "Emma", "Georg", "Theodor", "Peter", "Muhammad", "Rose",
	"Gustave", "Vladimir", "Gyorgy", "Rosa", "Joseph de", "Herbert", "Charles", "Karl", "Adam",
	"Thomas", "Pierre-Joseph", "Vinayak", "Joseph", "Oswald", "Lysander", "Russell",
	"Max", "Leo", "Leon", "Alexis de", "Mary Wollstonecraft", "Theodor Adorno",
	"Tariq", "Louis", "Gabriel Almond", "Hannah", "Raymond", "Antonio",
	"Isaiah", "Muammar", "Che", "Ho Chi", "Hans-Hermann", "C. L. R.", "Ruhollah"
]

const LAST_NAMES = [
	"Farabi", "Alighieri", "Aquinas", "Khaldun", "Salisbury",
	"Ockham", "Bentham", "Burke", "Franklin", "Grotius",
	"Herder", "Hobbes", "Kant", "Locke", "Machiavelli",
	"Madison", "Milton", "More", "Pufendorf", "Smith",
	"Rousseau", "Asad", "Asatryan", "Bakunin", "Bastiat",
	"Coleridge", "Cortes", "Durkheim", "Taylor", "Donoso",
	"Engels", "Evola", "Hayek", "Guenon", "Godwin",
	"Goldman", "Friedrich Hegel", "Wilhelm", "Herzl", "Kropotkin", "Iqbal",
	"Lane", "Le Bon", "Lenin", "Lukacs", "Luxemburg", "Maistre",
	"Marcuse", "Maurras", "Marx", "Stuart Mill", "Paine", "Proudhon",
	"Savarkar", "Muller", "Schumpeter", "Spengler", "Spooner", "Stirner",
	"Strauss", "Trotsky", "Tocqueville", "Weber", "Ali", "Althusser",
	"Berlin", "Minh", "Gaddafi", "Guevara", "Hoppe", "James",
	"Khomeini", "Kirk", "Negri", "Doe"
]

func generate_name() -> String:
	var first = FIRST_NAMES[randi() % FIRST_NAMES.size()]
	var last = LAST_NAMES[randi() % LAST_NAMES.size()]
	return "%s %s" % [first, last]
