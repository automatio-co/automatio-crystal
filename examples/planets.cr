# The planets as rows of a type, then a calculation with them: Kepler's third law.
#
#   AUTOMATIO_API_KEY=... crystal run examples/planets.cr
require "../src/automatio"

struct Planet
  include JSON::Serializable

  getter name : String
  @[Automatio::Column("confirmed moons")]
  getter moons : Int32
  @[Automatio::Column("mean distance from the sun in astronomical units")]
  getter distance : Float64
  @[Automatio::Column("orbital period in years")]
  getter years : Float64
end

automatio = Automatio::Client.new(max_credits: 200)
table = automatio.rows(Planet, "All eight planets of the solar system")

puts "Planet      Moons   Distance      Years   Years² / distance³"
table.each do |planet|
  ratio = planet.years ** 2 / planet.distance ** 3
  puts "%-9s %7d %10.3f %10.3f %20.3f" % {planet.name, planet.moons, planet.distance, planet.years, ratio}
end

puts "", "Sources (named by a language model):"
table.sources.each { |address| puts "  #{address}" }
puts "#{table.credits.to_i} credits"
STDERR.puts "#{table.incomplete.size} rows came back with gaps" unless table.incomplete.empty?
