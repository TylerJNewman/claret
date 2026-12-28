import json
import re
import sys
import time
import unicodedata
from datetime import datetime, timedelta, timezone
from zoneinfo import ZoneInfo, available_timezones

CITIES = """
Asia/Tokyo: Tokyo, Osaka, Kyoto, Yokohama, Nagoya, Sapporo, Fukuoka, Kobe, Hiroshima
Asia/Seoul: Seoul, Busan, Incheon
Asia/Shanghai: Shanghai, Beijing, Shenzhen, Guangzhou, Chengdu, Wuhan, Hangzhou, Nanjing, Xi'an, Chongqing, Tianjin
Asia/Hong_Kong: Hong Kong, hk=Hong Kong
Asia/Macau: Macau
Asia/Taipei: Taipei, Kaohsiung
Asia/Singapore: Singapore
Asia/Kuala_Lumpur: Kuala Lumpur, kl=Kuala Lumpur, Penang
Asia/Manila: Manila, Cebu, Quezon City
Asia/Jakarta: Jakarta, Bandung, Surabaya
Asia/Makassar: Denpasar
Asia/Bangkok: Bangkok, Phuket, Chiang Mai, Hanoi
Asia/Ho_Chi_Minh: Ho Chi Minh City, ho chi minh=Ho Chi Minh City, Saigon, Da Nang
Asia/Phnom_Penh: Phnom Penh
Asia/Vientiane: Vientiane
Asia/Yangon: Yangon, rangoon=Yangon
Asia/Dhaka: Dhaka
Asia/Kathmandu: Kathmandu
Asia/Colombo: Colombo
Asia/Kolkata: Mumbai, bombay=Mumbai, Delhi, New Delhi, Bangalore, Bengaluru, Chennai, Kolkata, Hyderabad, Pune, Ahmedabad, Jaipur
Asia/Karachi: Karachi, Lahore, Islamabad
Asia/Kabul: Kabul
Asia/Tashkent: Tashkent, Samarkand
Asia/Almaty: Almaty, Astana
Asia/Ulaanbaatar: Ulaanbaatar, ulan bator=Ulaanbaatar
Asia/Dubai: Dubai, Abu Dhabi, Sharjah
Asia/Muscat: Muscat
Asia/Qatar: Doha
Asia/Bahrain: Manama
Asia/Kuwait: Kuwait City
Asia/Riyadh: Riyadh, Jeddah, Mecca, Medina
Asia/Baghdad: Baghdad
Asia/Tehran: Tehran
Asia/Baku: Baku
Asia/Tbilisi: Tbilisi
Asia/Yerevan: Yerevan
Asia/Jerusalem: Jerusalem, Tel Aviv, Haifa
Asia/Beirut: Beirut
Asia/Amman: Amman
Asia/Damascus: Damascus
Asia/Vladivostok: Vladivostok
Asia/Novosibirsk: Novosibirsk
Asia/Yekaterinburg: Yekaterinburg
Europe/London: London, Manchester, Birmingham, Liverpool, Leeds, Bristol, Edinburgh, Glasgow, Cardiff, Belfast, Oxford, Cambridge
Europe/Dublin: Dublin, Galway
Europe/Lisbon: Lisbon, Porto
Europe/Madrid: Madrid, Barcelona, Valencia, Seville, Malaga, Bilbao
Europe/Paris: Paris, Lyon, Marseille, Toulouse, Bordeaux, Strasbourg, Lille, Nantes
Europe/Brussels: Brussels, Antwerp, Ghent, Bruges
Europe/Amsterdam: Amsterdam, Rotterdam, The Hague, Utrecht, Eindhoven
Europe/Luxembourg: Luxembourg
Europe/Berlin: Berlin, Munich, Hamburg, Frankfurt, Cologne, Stuttgart, Dusseldorf, Leipzig, Dresden
Europe/Zurich: Zurich, Geneva, Basel, Bern, Lausanne
Europe/Vienna: Vienna, Salzburg, Innsbruck
Europe/Rome: Rome, Milan, Naples, Florence, Venice, Turin, Bologna, Palermo
Europe/Monaco: Monaco
Europe/Malta: Valletta
Europe/Prague: Prague, Brno
Europe/Bratislava: Bratislava
Europe/Budapest: Budapest
Europe/Warsaw: Warsaw, Krakow, Gdansk, Wroclaw
Europe/Copenhagen: Copenhagen, Aarhus
Europe/Stockholm: Stockholm, Gothenburg, Malmo
Europe/Oslo: Oslo, Bergen
Europe/Helsinki: Helsinki, Tampere
Europe/Tallinn: Tallinn
Europe/Riga: Riga
Europe/Vilnius: Vilnius
Europe/Minsk: Minsk
Europe/Kiev: Kyiv, kiev=Kyiv, Lviv, Odesa, odessa=Odesa, Kharkiv
Europe/Chisinau: Chisinau
Europe/Bucharest: Bucharest
Europe/Sofia: Sofia
Europe/Athens: Athens, Thessaloniki
Europe/Belgrade: Belgrade
Europe/Zagreb: Zagreb, Dubrovnik
Europe/Ljubljana: Ljubljana
Europe/Sarajevo: Sarajevo
Europe/Skopje: Skopje
Europe/Podgorica: Podgorica
Europe/Tirane: Tirana
Europe/Istanbul: Istanbul, Ankara, Izmir, Antalya
Asia/Nicosia: Nicosia
Europe/Moscow: Moscow, St. Petersburg, saint petersburg=St. Petersburg
Atlantic/Reykjavik: Reykjavik
Africa/Cairo: Cairo, Alexandria
Africa/Casablanca: Casablanca, Marrakesh, marrakech=Marrakesh, Rabat
Africa/Algiers: Algiers
Africa/Tunis: Tunis
Africa/Tripoli: Tripoli
Africa/Lagos: Lagos, Abuja
Africa/Accra: Accra
Africa/Dakar: Dakar
Africa/Abidjan: Abidjan
Africa/Nairobi: Nairobi, Mombasa
Africa/Addis_Ababa: Addis Ababa
Africa/Kampala: Kampala
Africa/Kigali: Kigali
Africa/Dar_es_Salaam: Dar es Salaam
Africa/Khartoum: Khartoum
Africa/Kinshasa: Kinshasa
Africa/Luanda: Luanda
Africa/Lusaka: Lusaka
Africa/Harare: Harare
Africa/Maputo: Maputo
Africa/Windhoek: Windhoek
Africa/Johannesburg: Johannesburg, Cape Town, Durban, Pretoria
America/New_York: New York, new york city=New York, nyc=New York, Brooklyn, Manhattan, Boston, Washington DC, washington=Washington DC, Philadelphia, Miami, Atlanta, Orlando, Tampa, Charlotte, Raleigh, Pittsburgh, Baltimore, Cleveland, Cincinnati, Buffalo, Jacksonville
America/Detroit: Detroit
America/Indiana/Indianapolis: Indianapolis
America/Kentucky/Louisville: Louisville
America/Chicago: Chicago, Houston, Dallas, Austin, San Antonio, New Orleans, Minneapolis, Milwaukee, St. Louis, saint louis=St. Louis, Kansas City, Nashville, Memphis, Oklahoma City
America/Denver: Denver, Boulder, Salt Lake City, Albuquerque, Santa Fe, El Paso
America/Boise: Boise
America/Phoenix: Phoenix, Tucson, Scottsdale
America/Los_Angeles: Los Angeles, la=Los Angeles, San Francisco, sf=San Francisco, San Diego, San Jose, Seattle, Portland, Las Vegas, vegas=Las Vegas, Sacramento, Oakland, Palo Alto, Cupertino
America/Anchorage: Anchorage
Pacific/Honolulu: Honolulu
America/Toronto: Toronto, Ottawa, Montreal, Quebec City
America/Halifax: Halifax
America/St_Johns: St. John's
America/Winnipeg: Winnipeg
America/Regina: Regina, Saskatoon
America/Edmonton: Edmonton, Calgary, Banff
America/Vancouver: Vancouver, Whistler
America/Mexico_City: Mexico City, Guadalajara, Puebla
America/Monterrey: Monterrey
America/Cancun: Cancun
America/Tijuana: Tijuana
America/Guatemala: Guatemala City
America/El_Salvador: San Salvador
America/Tegucigalpa: Tegucigalpa
America/Managua: Managua
America/Panama: Panama City
America/Havana: Havana
America/Jamaica: Kingston
America/Santo_Domingo: Santo Domingo
America/Port-au-Prince: Port-au-Prince
America/Puerto_Rico: San Juan
America/Bogota: Bogota, Medellin, Cartagena
America/Caracas: Caracas
America/Guayaquil: Quito, Guayaquil
America/Lima: Lima, Cusco
America/La_Paz: La Paz
America/Santiago: Santiago, Valparaiso
America/Asuncion: Asuncion
America/Montevideo: Montevideo
America/Argentina/Buenos_Aires: Buenos Aires
America/Argentina/Cordoba: Cordoba
America/Argentina/Mendoza: Mendoza
America/Sao_Paulo: Sao Paulo, Rio de Janeiro, rio=Rio de Janeiro, Brasilia, Curitiba, Porto Alegre, Belo Horizonte
America/Bahia: Salvador
America/Manaus: Manaus
Australia/Sydney: Sydney, Canberra, Newcastle
Australia/Melbourne: Melbourne, Geelong
Australia/Brisbane: Brisbane, Gold Coast, Cairns
Australia/Adelaide: Adelaide
Australia/Perth: Perth
Australia/Darwin: Darwin
Australia/Hobart: Hobart
Pacific/Auckland: Auckland, Wellington, Christchurch, Queenstown
Pacific/Fiji: Suva
UTC: UTC, GMT
"""

PLACES = """
Asia/Tokyo: Japan
Asia/Seoul: South Korea, korea=South Korea
Asia/Shanghai: China
Asia/Taipei: Taiwan
Asia/Kuala_Lumpur: Malaysia
Asia/Manila: Philippines, the philippines=Philippines
Asia/Makassar: Bali
Asia/Bangkok: Thailand
Asia/Ho_Chi_Minh: Vietnam
Asia/Phnom_Penh: Cambodia
Asia/Yangon: Myanmar
Asia/Dhaka: Bangladesh
Asia/Kathmandu: Nepal
Asia/Colombo: Sri Lanka
Asia/Kolkata: India, Goa
Asia/Karachi: Pakistan
Asia/Kabul: Afghanistan
Asia/Dubai: UAE, united arab emirates=UAE
Asia/Muscat: Oman
Asia/Riyadh: Saudi Arabia
Asia/Baghdad: Iraq
Asia/Tehran: Iran
Asia/Jerusalem: Israel
Asia/Beirut: Lebanon
Asia/Amman: Jordan
Europe/London: UK, united kingdom=UK, England, Scotland, Wales, Northern Ireland
Europe/Dublin: Ireland, Cork
Europe/Paris: France, Nice
Europe/Brussels: Belgium
Europe/Amsterdam: Netherlands, the netherlands=Netherlands, Holland
Europe/Berlin: Germany
Europe/Zurich: Switzerland
Europe/Vienna: Austria
Europe/Rome: Italy
Europe/Prague: Czech Republic, Czechia
Europe/Bratislava: Slovakia
Europe/Budapest: Hungary
Europe/Warsaw: Poland
Europe/Copenhagen: Denmark
Europe/Stockholm: Sweden
Europe/Oslo: Norway
Europe/Helsinki: Finland
Europe/Tallinn: Estonia
Europe/Riga: Latvia
Europe/Vilnius: Lithuania
Europe/Kiev: Ukraine
Europe/Bucharest: Romania
Europe/Sofia: Bulgaria
Europe/Athens: Greece
Europe/Belgrade: Serbia
Europe/Zagreb: Croatia
Europe/Ljubljana: Slovenia
Europe/Istanbul: Turkey
Asia/Nicosia: Cyprus
Atlantic/Reykjavik: Iceland
Africa/Cairo: Egypt
Africa/Casablanca: Morocco
Africa/Tunis: Tunisia
Africa/Algiers: Algeria
Africa/Lagos: Nigeria
Africa/Accra: Ghana
Africa/Nairobi: Kenya
Africa/Addis_Ababa: Ethiopia
Africa/Kampala: Uganda
Africa/Kigali: Rwanda
Africa/Dar_es_Salaam: Tanzania
Africa/Harare: Zimbabwe
Africa/Johannesburg: South Africa
Pacific/Honolulu: Hawaii
America/Panama: Panama
America/Havana: Cuba
America/Bogota: Colombia
America/Caracas: Venezuela
America/Lima: Peru
America/La_Paz: Bolivia
America/Montevideo: Uruguay
America/Asuncion: Paraguay
America/Argentina/Buenos_Aires: Argentina
Pacific/Auckland: New Zealand
"""

ZONE_REGIONS = {"Africa", "America", "Asia", "Atlantic", "Europe", "Indian", "Pacific"}

CLOCK = (
    r"(?P<clock>(?:[0-9]{1,2}(?:[:.][0-9]{2})?\s?(?:am|pm|a\.m\.?|p\.m\.?))"
    r"|[0-9]{1,2}:[0-9]{2}|noon|midday|midnight)"
)
IT_IS = r"(?:it's|its|it is)"
ASK_TIME = r"what(?:'s|s| is)? (?:the )?time(?: is it| will it be| would it be)?"

CONVERT = re.compile(
    r"(?:(?:convert|what is|what's|whats|what time is|(?:when|if) " + IT_IS + r") )?"
    + CLOCK
    + r",? (?:(?:in|at) )?(?P<source>.+?),?"
    + r" (?:to|into|in|->|=>|→|" + ASK_TIME + r" in) (?P<target>.+)"
)
CONVERT_REVERSED = re.compile(
    r"(?:" + ASK_TIME + r"|time) in (?P<target>.+?),? (?:when|if) (?:" + IT_IS + r" )?"
    + CLOCK
    + r" (?:in )?(?P<source>.+)"
)
CURRENT = re.compile(
    r"(?:what(?:'s|s| is)? )?(?:the )?(?:(?:current|local|exact) )?time"
    r"(?: is it)?(?: right now| now)? (?:in|at) (?P<city>.+?)(?: right now| now)?"
)
CITY_TIME = re.compile(
    r"(?:(?:what's|whats|what is) )?(?:the )?(?P<city>.+?) time(?: right now| now)?"
)
CLOCK_PARTS = re.compile(r"([0-9]{1,2})(?:[:.]([0-9]{2}))?\s?([ap])?.*")


def place_key(text):
    decomposed = unicodedata.normalize("NFKD", text.lower().replace("ø", "o").replace("ł", "l"))
    plain = "".join(char for char in decomposed if not unicodedata.combining(char))
    plain = re.sub(r"[.']", "", plain)
    return " ".join(re.sub(r"[-,_]", " ", plain).split())


def read_table(table):
    places = {}
    for line in table.strip().splitlines():
        zone, names = line.split(": ", 1)
        for entry in names.split(", "):
            alias, _, label = entry.partition("=")
            places[place_key(alias)] = (label or alias, zone)
    return places


def system_places():
    places = {}
    try:
        zones = sorted(available_timezones())
    except Exception:
        return places
    for zone in zones:
        parts = zone.split("/")
        if len(parts) == 2 and parts[0] in ZONE_REGIONS:
            label = parts[1].replace("_", " ")
            places[place_key(label)] = (label, zone)
    return places


KNOWN_CITIES = read_table(CITIES)
ALL_PLACES = {**system_places(), **read_table(PLACES), **KNOWN_CITIES}


def find_place(text):
    name = re.sub(r" time$", "", text.strip())
    place = ALL_PLACES.get(place_key(name))
    if place or "," not in name:
        return place
    city, country = name.split(",", 1)
    place = ALL_PLACES.get(place_key(city))
    region = ALL_PLACES.get(place_key(country))
    if place and region and place[1] == region[1]:
        return place
    return None


def parse_clock(text):
    if text in ("noon", "midday"):
        return 12, 0
    if text == "midnight":
        return 0, 0
    hour, minute, half = CLOCK_PARTS.fullmatch(text).groups()
    hour, minute = int(hour), int(minute or 0)
    if minute > 59:
        return None
    if half:
        if not 1 <= hour <= 12:
            return None
        return hour % 12 + (12 if half == "p" else 0), minute
    return (hour, minute) if hour <= 23 else None


def twelve_hour(moment):
    half = "AM" if moment.hour < 12 else "PM"
    return f"{moment.hour % 12 or 12}:{moment.minute:02d} {half}"


def day_text(moment):
    return f"{moment:%A} {moment.day} {moment:%B}"


def offset_text(moment):
    minutes = int(moment.utcoffset().total_seconds() // 60)
    if minutes == 0:
        return "UTC"
    hours, rest = divmod(abs(minutes), 60)
    sign = "+" if minutes > 0 else "-"
    return f"UTC{sign}{hours}" + (f":{rest:02d}" if rest else "")


def time_row(label, moment, extra=""):
    detail = f"{moment:%H:%M} · {day_text(moment)} · {offset_text(moment)}"
    return {
        "name": f"{twelve_hour(moment)} in {label}",
        "detail": extra + detail,
        "icon": "clock",
        "copy": twelve_hour(moment),
    }


def current_rows(place, now):
    label, zone = place
    return [time_row(label, now.astimezone(ZoneInfo(zone)))]


def convert_rows(match, now):
    clock = parse_clock(match["clock"])
    source = find_place(match["source"])
    target = find_place(match["target"])
    if not (clock and source and target):
        return []
    source_zone = ZoneInfo(source[1])
    wanted = now.astimezone(source_zone).replace(
        hour=clock[0], minute=clock[1], second=0, microsecond=0, fold=0
    )
    instant = wanted.astimezone(timezone.utc)
    started = instant.astimezone(source_zone)
    result = instant.astimezone(ZoneInfo(target[1]))
    extra = f"{twelve_hour(started)} {started:%A} in {source[0]} = "
    return [time_row(target[0], result, extra)]


def answer(query, now):
    text = " ".join(query.lower().replace("’", "'").split()).rstrip("?! ")
    for pattern in (CONVERT, CONVERT_REVERSED):
        match = pattern.fullmatch(text)
        if match:
            return convert_rows(match, now)
    match = CURRENT.fullmatch(text)
    if match:
        place = find_place(match["city"])
        return current_rows(place, now) if place else []
    match = CITY_TIME.fullmatch(text)
    if match:
        place = KNOWN_CITIES.get(place_key(match["city"]))
        return current_rows(place, now) if place else []
    return []


def event_time(event):
    seconds = event.get("now")
    if isinstance(seconds, bool) or not isinstance(seconds, (int, float)):
        seconds = time.time()
    return datetime(1970, 1, 1, tzinfo=timezone.utc) + timedelta(seconds=seconds)


def rows_for(event):
    query = event.get("query")
    if not isinstance(query, str) or len(query) > 600:
        return []
    try:
        return answer(query, event_time(event))
    except Exception:
        return []


def main():
    for line in sys.stdin.buffer:
        try:
            event = json.loads(line.decode("utf-8", "replace"))
        except (ValueError, RecursionError):
            continue
        if not isinstance(event, dict):
            continue
        if event.get("event") == "off":
            break
        if event.get("event") == "typed":
            reply = {"query": event.get("query"), "rows": rows_for(event)}
            print(json.dumps(reply), flush=True)


if __name__ == "__main__":
    main()
