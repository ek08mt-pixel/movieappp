import SwiftUI
import Speech
import AVFoundation

struct SearchView: View {
    @StateObject private var vm = SearchViewModel()
    @FocusState private var focused: Bool
    @Environment(\.dismiss) var dismiss
    @State private var selectedMovie: Movie?
    @State private var selectedActor: Actor?
    @State private var recommendedMovie: Movie?
    @State private var recommendedMovies: [Movie] = []
    @State private var showEmmewChat = false
    @State private var searchMode: SearchMode = .movies
    @State private var actors: [Actor] = []
    @State private var trendingActors: [Actor] = []
    @State private var recentSearches: [String] = UserDefaults.standard.stringArray(forKey: "recentSearches") ?? []
    @State private var showFullRecommend = false
    @State private var hotMovies: [Movie] = []
    @State private var currentPage = 1
    @State private var totalPages = 5
    @StateObject private var voice = VoiceSearchManager()
    @State private var showVoice = false

    // Bộ lọc Mad Libs
    @State private var filterExpanded: Bool = true
    @State private var filterType: FilterType = .all
    @State private var filterCountries: Set<FilterCountry> = []
    @State private var filterGenres: Set<FilterGenre> = []
    @State private var filterAnimeGenres: Set<AnimeGenre> = []
    @State private var filterYear: FilterYear = .all
    @State private var filterActorText: String = ""
    @State private var filterResults: [Movie] = []
    @State private var filterLoading: Bool = false
    @State private var filterLoadingText: String = ""
    @State private var filterError: String? = nil
    @State private var filterHasRun: Bool = false
    @State private var activeDropdown: DropdownKind? = nil
    @State private var yearInputText: String = ""
    @State private var showHotHits: Bool = true
    @State private var filterTask: Task<Void, Never>? = nil

    enum SearchMode: String, CaseIterable { case movies = "Phim", actors = "Diễn viên" }

    enum DropdownKind: String, Identifiable {
        case type, country, genre, year
        var id: String { rawValue }
    }

    var onSelectMovie: ((Movie) -> Void)?

    private let columns = [GridItem(.flexible(), spacing: 15), GridItem(.flexible(), spacing: 15), GridItem(.flexible(), spacing: 15)]
    private let actorColumns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack {
            ZStack(alignment: .topLeading) {
                ZStack {
                    Color.black.opacity(0.75)
                    VisualEffectBlur(blurStyle: .systemUltraThinMaterialDark)
                }
                .ignoresSafeArea()
                .onTapGesture { focused = false }

                VStack(spacing: 0) {
                    searchHeader

                    if !vm.query.isEmpty && searchMode == .movies {
                        movieSearchResults
                    } else if !vm.query.isEmpty && searchMode == .actors {
                        actorSearchResults
                    } else {
                        emptyQueryContent
                    }
                }

                if showVoice {
                    VoiceSearchOverlay(
                        text: voice.transcript,
                        audioLevel: voice.audioLevel,
                        onCancel: {
                            voice.stop()
                            showVoice = false
                        }
                    )
                    .transition(.opacity)
                    .zIndex(100)
                }

                if let kind = activeDropdown {
                    dropdownOverlay(kind)
                }
            }
            .fullScreenCover(item: $selectedMovie) { movie in MovieDetailView(movie: movie) }
            .fullScreenCover(item: $selectedActor) { actor in ActorDetailView(actor: actor) }
            .sheet(isPresented: $showEmmewChat) {
                EmmewChatView(movies: recommendedMovies)
            }
        }
        .onAppear {
            voice.setOnComplete { text in
                print("VOICE onComplete text='\(text)'")
                showVoice = false
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else {
                    print("VOICE empty, abort search")
                    return
                }
                vm.query = trimmed
                Task {
                    await performSearch()
                    print("VOICE after search: query='\(vm.query)' results=\(vm.results.count)")
                }
            }
            Task {
                await vm.loadTrending()
                if vm.results.isEmpty { vm.results = vm.trending }
                if recommendedMovie == nil {
                    recommendedMovie = vm.results.randomElement()
                    await loadRecommended()
                }
                await loadHotMovies()
                await loadTrendingActors()
            }
        }
    }

    // MARK: - Subviews
    var searchHeader: some View {
        VStack(spacing: 8) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundColor(.gray)
                TextField(searchMode == .movies ? "Tìm phim..." : "Tìm diễn viên...", text: $vm.query)
                    .focused($focused)
                    .foregroundColor(.white)
                    .onSubmit { saveSearch(vm.query) }
                    .onChange(of: vm.query) { _ in Task { await performSearch() } }
                Button {
                    showVoice = true
                    voice.start()
                } label: {
                    Image(systemName: "mic.fill").font(.system(size: 14, weight: .medium)).foregroundColor(.white.opacity(0.7))
                }
                if !vm.query.isEmpty {
                    Button { vm.query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundColor(.gray) }
                }
                if focused {
                    Button("Đóng") { focused = false }.foregroundColor(.white).font(.caption)
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 20).fill(.ultraThinMaterial.opacity(0.7)))
            .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.2), lineWidth: 1))
            .onTapGesture { focused = true }

            Picker("", selection: $searchMode) {
                ForEach(SearchMode.allCases, id: \.self) { mode in Text(mode.rawValue).tag(mode) }
            }
            .pickerStyle(.segmented)
            .onChange(of: searchMode) { _ in
                vm.query = ""
                actors = []
                vm.results = vm.trending
                focused = false
            }
        }
        .padding(.horizontal).padding(.top, 54)
    }

    var movieSearchResults: some View {
        Group {
            if vm.results.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "movieclapper").font(.system(size: 40)).foregroundColor(.gray)
                    Text("Không tìm thấy").foregroundColor(.gray)
                }.frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: columns, spacing: 15) {
                        ForEach(vm.results) { movie in
                            MovieCardView(movie: movie) {
                                saveSearch(movie.title)
                                if let callback = onSelectMovie { callback(movie); dismiss() }
                                else { selectedMovie = movie }
                            }
                        }
                    }.padding(.horizontal, 16).padding(.bottom, 100)
                }
            }
        }
    }

    var actorSearchResults: some View {
        Group {
            if actors.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "person.fill.questionmark").font(.system(size: 40)).foregroundColor(.gray)
                    Text("Không tìm thấy diễn viên").foregroundColor(.gray)
                }.frame(maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: actorColumns, spacing: 14) {
                        ForEach(actors) { actor in
                            Button { selectedActor = actor } label: {
                                VStack(spacing: 8) {
                                    if let url = actor.profileURL {
                                        CachedAsyncImage(url: url).aspectRatio(contentMode: .fill).frame(width: 80, height: 80).clipShape(Circle()).overlay(Circle().stroke(.white.opacity(0.2), lineWidth: 1))
                                    } else {
                                        Circle().fill(.ultraThinMaterial.opacity(0.4)).frame(width: 80, height: 80).overlay(Text(String(actor.name.prefix(1))).font(.system(size: 30, weight: .bold)).foregroundColor(.gray))
                                    }
                                    Text(actor.name).font(.system(size: 11, weight: .medium)).foregroundColor(.white).lineLimit(2).multilineTextAlignment(.center)
                                }
                            }
                        }
                    }.padding(.horizontal, 16).padding(.bottom, 100)
                }
            }
        }
    }

    var emptyQueryContent: some View {
        ScrollView {
            if searchMode == .movies {
                recommendationSection
                if focused && !recentSearches.isEmpty { recentSearchesSection }
                if !focused { filterSection }
                if !focused && showHotHits {
                    hotHitsSection
                }
            } else {
                trendingActorsSection
            }
        }
    }

    // MARK: - Bộ lọc Mad Libs
    var filterSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Bộ lọc").font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                Spacer()
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { filterExpanded.toggle() }
                    showHotHits = true
                } label: {
                    Text(filterExpanded ? "Thu gọn" : "Mở rộng")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white.opacity(0.75))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(.white.opacity(0.08)))
                        .overlay(Capsule().stroke(.white.opacity(0.15), lineWidth: 0.5))
                }
            }

            if filterExpanded {
                VStack(alignment: .leading, spacing: 10) {
                    filterSentence
                    filterActorField
                    if filterType == .anime {
                        Text("Lọc theo diễn viên không áp dụng cho Anime")
                            .font(.system(size: 10))
                            .foregroundColor(.white.opacity(0.4))
                            .padding(.horizontal, 4)
                    }
                    HStack(spacing: 10) {
                        Spacer()
                        Button { resetFilter() } label: {
                            Text("Đặt lại")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.white.opacity(0.8))
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(Capsule().fill(.white.opacity(0.08)))
                                .overlay(Capsule().stroke(.white.opacity(0.15), lineWidth: 0.5))
                        }
                        Button { startFilter() } label: {
                            HStack(spacing: 6) {
                                if filterLoading {
                                    ProgressView().tint(.black).scaleEffect(0.7)
                                }
                                Text("Xem kết quả")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(.black)
                            }
                            .padding(.horizontal, 16).padding(.vertical, 8)
                            .background(Capsule().fill(.white))
                        }
                        .disabled(filterLoading)
                    }
                }
                .padding(14)
                .background(
                    ZStack {
                        RoundedRectangle(cornerRadius: 18)
                            .fill(.ultraThinMaterial.opacity(0.35))
                        RoundedRectangle(cornerRadius: 18)
                            .fill(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(0.10),
                                        Color.white.opacity(0.02),
                                        Color.clear
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        RoundedRectangle(cornerRadius: 18)
                            .fill(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.35), Color.white.opacity(0.0)],
                                    startPoint: .top,
                                    endPoint: .center
                                )
                            )
                            .blendMode(.screen)
                            .frame(height: 12)
                            .frame(maxHeight: .infinity, alignment: .top)
                            .padding(.horizontal, 14)
                            .allowsHitTesting(false)
                        RoundedRectangle(cornerRadius: 18)
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(0.55),
                                        Color.white.opacity(0.15),
                                        Color.white.opacity(0.05)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.9
                            )
                    }
                )
                .shadow(color: .black.opacity(0.35), radius: 14, x: 0, y: 6)
                .shadow(color: Color.white.opacity(0.08), radius: 1, x: 0, y: -1)

                if filterLoading && !filterLoadingText.isEmpty {
                    HStack(spacing: 8) {
                        ProgressView().tint(.white).scaleEffect(0.8)
                        Text(filterLoadingText)
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.7))
                    }
                    .padding(.horizontal, 4)
                }

                if let err = filterError {
                    Text(err)
                        .font(.system(size: 11))
                        .foregroundColor(.red.opacity(0.8))
                        .padding(.horizontal, 4)
                }

                if filterHasRun && !filterResults.isEmpty {
                    filterResultsGrid
                } else if filterHasRun && filterResults.isEmpty && !filterLoading && filterError == nil {
                    Text("Không có phim nào khớp điều kiện.")
                        .font(.system(size: 12))
                        .foregroundColor(.gray)
                        .padding(.horizontal, 4)
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 20)
    }

    var filterSentence: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("Xem").font(.system(size: 13)).foregroundColor(.white.opacity(0.75))
                chipType.frame(maxWidth: .infinity)
                Text("từ").font(.system(size: 13)).foregroundColor(.white.opacity(0.75))
                chipCountries.frame(maxWidth: .infinity)
            }
            HStack(spacing: 6) {
                Text("thể loại").font(.system(size: 13)).foregroundColor(.white.opacity(0.75))
                chipGenres.frame(maxWidth: .infinity)
                Text("phát hành").font(.system(size: 13)).foregroundColor(.white.opacity(0.75))
                chipYear.frame(maxWidth: .infinity)
            }
        }
    }

    var chipType: some View {
        Button { activeDropdown = .type } label: {
            LiquidGlassChip(text: filterType.displayName, tint: Color(red: 0.35, green: 0.65, blue: 0.95))
        }
        .buttonStyle(.plain)
    }

    var chipCountries: some View {
        Button { activeDropdown = .country } label: {
            LiquidGlassChip(text: countryChipText, tint: Color(red: 0.65, green: 0.45, blue: 0.95))
        }
        .buttonStyle(.plain)
    }

    var countryChipText: String {
        if filterCountries.isEmpty { return "Tất cả" }
        if filterCountries.count == 1 { return filterCountries.first!.displayName }
        return "\(filterCountries.count) quốc gia"
    }

    var chipGenres: some View {
        Button { activeDropdown = .genre } label: {
            LiquidGlassChip(text: genreChipText, tint: Color(red: 0.95, green: 0.5, blue: 0.7))
        }
        .buttonStyle(.plain)
    }

    var genreChipText: String {
        if filterType == .anime {
            if filterAnimeGenres.isEmpty { return "Tất cả" }
            if filterAnimeGenres.count == 1 { return filterAnimeGenres.first!.displayName }
            return "\(filterAnimeGenres.count) thể loại"
        } else {
            if filterGenres.isEmpty { return "Tất cả" }
            if filterGenres.count == 1 { return filterGenres.first!.displayName }
            return "\(filterGenres.count) thể loại"
        }
    }

    var chipYear: some View {
        HStack {
            Spacer(minLength: 0)
            Button { activeDropdown = .year } label: {
                LiquidGlassChip(text: filterYear.displayName, tint: Color(red: 0.95, green: 0.78, blue: 0.35))
            }
            .buttonStyle(.plain)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    func dropdownOverlay(_ kind: DropdownKind) -> some View {
        ZStack {
            Color.black.opacity(0.4).ignoresSafeArea()
                .onTapGesture { activeDropdown = nil }
            VStack(spacing: 0) {
                HStack {
                    Spacer()
                    Button { activeDropdown = nil } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.white.opacity(0.7))
                            .padding(6)
                            .background(Circle().fill(.white.opacity(0.08)))
                    }
                }
                .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 4)
                Divider().background(Color.white.opacity(0.1))
                dropdownContent(kind)
            }
            .frame(width: 260, height: 380)
            .background(
                RoundedRectangle(cornerRadius: 18)
                    .fill(.ultraThinMaterial.opacity(0.98))
                    .overlay(RoundedRectangle(cornerRadius: 18).stroke(.white.opacity(0.15), lineWidth: 0.5))
            )
            .shadow(color: .black.opacity(0.4), radius: 12, x: 0, y: 4)
        }
        .zIndex(200)
    }

    @ViewBuilder
    func dropdownContent(_ kind: DropdownKind) -> some View {
        switch kind {
        case .type:
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    ForEach(FilterType.allCases, id: \.self) { t in
                        dropdownRow(text: t.displayName, selected: filterType == t) {
                            filterType = t
                            filterGenres = []
                            filterAnimeGenres = []
                            activeDropdown = nil
                        }
                    }
                }
            }
        case .country:
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    dropdownRow(text: "Tất cả", selected: filterCountries.isEmpty) {
                        filterCountries = []
                        activeDropdown = nil
                    }
                    ForEach(FilterCountry.allCases, id: \.self) { c in
                        dropdownRow(text: c.displayName, selected: filterCountries.contains(c)) {
                            if filterCountries.contains(c) { filterCountries.remove(c) } else { filterCountries.insert(c) }
                        }
                    }
                }
            }
        case .genre:
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    if filterType == .anime {
                        dropdownRow(text: "Tất cả", selected: filterAnimeGenres.isEmpty) {
                            filterAnimeGenres = []
                            activeDropdown = nil
                        }
                        ForEach(AnimeGenre.allCases, id: \.self) { g in
                            dropdownRow(text: g.displayName, selected: filterAnimeGenres.contains(g)) {
                                if filterAnimeGenres.contains(g) { filterAnimeGenres.remove(g) } else { filterAnimeGenres.insert(g) }
                            }
                        }
                    } else {
                        dropdownRow(text: "Tất cả", selected: filterGenres.isEmpty) {
                            filterGenres = []
                            activeDropdown = nil
                        }
                        ForEach(FilterGenre.allCases, id: \.self) { g in
                            dropdownRow(text: g.displayName, selected: filterGenres.contains(g)) {
                                if filterGenres.contains(g) { filterGenres.remove(g) } else { filterGenres.insert(g) }
                            }
                        }
                    }
                }
            }
        case .year:
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    dropdownRow(text: "Tất cả", selected: filterYear == .all) {
                        filterYear = .all
                        activeDropdown = nil
                    }
                    if filterType != .anime {
                        dropdownRow(text: "Trước 2000", selected: filterYear == .before2000) {
                            filterYear = .before2000
                            activeDropdown = nil
                        }
                    }
                    ForEach(yearList(), id: \.self) { y in
                        dropdownRow(text: "\(y)", selected: filterYear == .specific(y)) {
                            filterYear = .specific(y)
                            activeDropdown = nil
                        }
                    }
                    HStack(spacing: 8) {
                        TextField("Nhập năm...", text: $yearInputText)
                            .keyboardType(.numberPad)
                            .textFieldStyle(.plain)
                            .font(.system(size: 13))
                            .foregroundColor(.white)
                            .padding(8)
                            .background(RoundedRectangle(cornerRadius: 8).fill(.white.opacity(0.08)))
                        Button("OK") {
                            if let y = Int(yearInputText), (1900...2100).contains(y) {
                                filterYear = .specific(y)
                                yearInputText = ""
                                activeDropdown = nil
                            }
                        }
                        .font(.system(size: 12, weight: .bold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 12).padding(.vertical, 8)
                        .background(Capsule().fill(.white))
                    }
                    .padding(.horizontal, 12).padding(.vertical, 10)
                }
            }
        }
    }

    func yearList() -> [Int] {
        var arr: [Int] = []
        for y in stride(from: 2026, through: 2000, by: -1) {
            arr.append(y)
        }
        return arr
    }

    @ViewBuilder
    func dropdownRow(text: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(text)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundColor(.white)
                Spacer()
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundColor(.yellow)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(selected ? Color.white.opacity(0.06) : Color.clear)
        }
    }

    var filterActorField: some View {
        HStack(spacing: 8) {
            Image(systemName: "person.fill").font(.system(size: 12)).foregroundColor(.white.opacity(0.5))
            TextField("Diễn viên tham gia...", text: $filterActorText)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundColor(.white)
                .autocorrectionDisabled(true)
                .textInputAutocapitalization(.never)
            if !filterActorText.isEmpty {
                Button { filterActorText = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundColor(.white.opacity(0.4))
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(.ultraThinMaterial.opacity(0.4))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.18), lineWidth: 0.6))
        )
    }

    var filterResultsGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Kết quả (\(filterResults.count))")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(.white.opacity(0.75))
            LazyVGrid(columns: columns, spacing: 15) {
                ForEach(filterResults) { movie in
                    MovieCardView(movie: movie) {
                        if let callback = onSelectMovie { callback(movie); dismiss() }
                        else { selectedMovie = movie }
                    }
                }
            }
        }
    }

    var recommendationSection: some View {
        Group {
            if let movie = recommendedMovie, !focused {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Emmew Recommended").font(.system(size: 13, weight: .bold)).foregroundColor(.white.opacity(0.6))

                    if !showFullRecommend {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Bí quyết chọn phim hay mỗi ngày cho bạn ✨").font(.system(size: 14, weight: .medium)).foregroundColor(.white.opacity(0.8))
                            HStack(spacing: 10) {
                                Button { showFullRecommend = true } label: {
                                    Text("RCM").font(.system(size: 13, weight: .bold)).foregroundColor(.black).padding(.horizontal, 20).padding(.vertical, 8).background(Capsule().fill(.white))
                                }
                                Button { showEmmewChat = true } label: {
                                    Text("Hỏi Emmew").font(.system(size: 13, weight: .medium)).foregroundColor(.yellow).padding(.horizontal, 20).padding(.vertical, 8).background(Capsule().fill(.yellow.opacity(0.15)))
                                }
                            }
                        }
                    } else {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(movie.title).font(.system(size: 16, weight: .bold)).foregroundColor(.white).lineLimit(2)
                                if let year = movie.releaseDate?.prefix(4) {
                                    Text("\(year) • \(movie.mediaType == "tv" ? "Phim bộ" : "Phim lẻ") • FHD").font(.system(size: 11)).foregroundColor(.gray)
                                }
                                HStack(spacing: 4) {
                                    Image(systemName: "star.fill").font(.system(size: 9)).foregroundColor(.yellow)
                                    Text(movie.ratingText).font(.system(size: 10)).foregroundColor(.gray)
                                }
                                HStack(spacing: 8) {
                                    Button { Task { await loadAnotherRecommend() } } label: {
                                        Text("Rcm lại").font(.system(size: 11, weight: .medium)).foregroundColor(.white).padding(.horizontal, 12).padding(.vertical, 6).background(Capsule().fill(.white.opacity(0.1)))
                                    }
                                    Button { selectedMovie = movie } label: {
                                        Text("Xem ngay").font(.system(size: 11, weight: .bold)).foregroundColor(.black).padding(.horizontal, 12).padding(.vertical, 6).background(Capsule().fill(.white))
                                    }
                                    Button { showEmmewChat = true } label: {
                                        Text("Hỏi Emmew").font(.system(size: 11, weight: .medium)).foregroundColor(.yellow).padding(.horizontal, 12).padding(.vertical, 6).background(Capsule().fill(.yellow.opacity(0.15)))
                                    }
                                }
                            }
                            Spacer()
                            CachedAsyncImage(url: movie.posterURL).aspectRatio(2/3, contentMode: .fill).frame(width: 80, height: 120).clipShape(RoundedRectangle(cornerRadius: 10)).id(movie.id)
                        }
                    }
                }
                .padding(16)
                .background(RoundedRectangle(cornerRadius: 16).fill(.ultraThinMaterial.opacity(0.4)))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.15), lineWidth: 0.5))
                .padding(.horizontal, 16)
                .padding(.top, 16)
            }
        }
    }

    var recentSearchesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Tìm kiếm gần đây").font(.system(size: 13, weight: .semibold)).foregroundColor(.gray)
                Spacer()
                Button("Xóa tất cả") {
                    recentSearches.removeAll()
                    saveRecent()
                }.font(.system(size: 11)).foregroundColor(.white.opacity(0.5))
            }.padding(.horizontal, 16)

            FlowLayout(spacing: 8) {
                ForEach(recentSearches, id: \.self) { term in
                    HStack(spacing: 6) {
                        Button { vm.query = term; Task { await performSearch() } } label: {
                            Text(term).font(.system(size: 13)).foregroundColor(.white)
                        }
                        Button { recentSearches.removeAll { $0 == term }; saveRecent() } label: {
                            Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundColor(.white.opacity(0.6))
                        }
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(RoundedRectangle(cornerRadius: 16).fill(.ultraThinMaterial.opacity(0.4)))
                    .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.1), lineWidth: 0.5))
                }
            }.padding(.horizontal, 16)
        }.padding(.top, 16)
    }

    var hotHitsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Hot hit dạo này").font(.system(size: 15, weight: .bold)).foregroundColor(.white).padding(.horizontal, 16)
            LazyVGrid(columns: columns, spacing: 15) {
                ForEach(hotMovies) { movie in
                    MovieCardView(movie: movie) {
                        if let callback = onSelectMovie { callback(movie); dismiss() }
                        else { selectedMovie = movie }
                    }
                }
            }.padding(.horizontal, 16)

            HStack(spacing: 16) {
                Button {
                    if currentPage > 1 { currentPage -= 1; Task { await loadHotMovies() } }
                } label: {
                    Text("< trước").font(.system(size: 11, weight: .medium)).foregroundColor(currentPage > 1 ? .white : .gray.opacity(0.5))
                }
                ForEach(1...totalPages, id: \.self) { page in
                    Button { currentPage = page; Task { await loadHotMovies() } } label: {
                        Text("\(page)").font(.system(size: 12, weight: page == currentPage ? .bold : .regular)).foregroundColor(page == currentPage ? .black : .white).frame(width: 28, height: 28).background(page == currentPage ? .white : .white.opacity(0.1)).clipShape(Circle())
                    }
                }
                Button {
                    if currentPage < totalPages { currentPage += 1; Task { await loadHotMovies() } }
                } label: {
                    Text("sau >").font(.system(size: 11, weight: .medium)).foregroundColor(currentPage < totalPages ? .white : .gray.opacity(0.5))
                }
            }.frame(maxWidth: .infinity).padding(.vertical, 16)
        }.padding(.top, 20)
    }

    var trendingActorsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Diễn viên hot").font(.system(size: 15, weight: .bold)).foregroundColor(.white).padding(.horizontal, 16)
            LazyVGrid(columns: actorColumns, spacing: 14) {
                ForEach(trendingActors) { actor in
                    Button { selectedActor = actor } label: {
                        VStack(spacing: 8) {
                            if let url = actor.profileURL {
                                CachedAsyncImage(url: url).aspectRatio(contentMode: .fill).frame(width: 80, height: 80).clipShape(Circle()).overlay(Circle().stroke(.white.opacity(0.2), lineWidth: 1))
                            } else {
                                Circle().fill(.ultraThinMaterial.opacity(0.4)).frame(width: 80, height: 80).overlay(Text(String(actor.name.prefix(1))).font(.system(size: 30, weight: .bold)).foregroundColor(.gray))
                            }
                            Text(actor.name).font(.system(size: 11, weight: .medium)).foregroundColor(.white).lineLimit(2).multilineTextAlignment(.center)
                        }
                    }
                }
            }.padding(.horizontal, 16).padding(.bottom, 100)
        }.padding(.top, 20)
    }

    // MARK: - Functions
    func saveSearch(_ term: String) {
        guard !term.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        recentSearches.removeAll { $0 == term }
        recentSearches.insert(term, at: 0)
        if recentSearches.count > 10 { recentSearches = Array(recentSearches.prefix(10)) }
        saveRecent()
    }

    func saveRecent() { UserDefaults.standard.set(recentSearches, forKey: "recentSearches") }

    func loadRecommended() async {
        guard let movie = recommendedMovie else { return }
        let similar = (try? await APIService.shared.similar(movieId: movie.id, mediaType: movie.mediaType)) ?? []
        await MainActor.run { recommendedMovies = similar }
    }

    func loadAnotherRecommend() async {
        let allMovies = vm.results.isEmpty ? vm.trending : vm.results
        guard !allMovies.isEmpty else { return }
        let otherMovies = allMovies.filter { $0.id != recommendedMovie?.id }
        if let newMovie = otherMovies.randomElement() {
            await MainActor.run { recommendedMovie = newMovie; recommendedMovies = [] }
            await loadRecommended()
        }
    }

    func loadHotMovies() async {
        let urlString = "https://api.themoviedb.org/3/discover/movie?api_key=b6be36c1c5788565fec6a24811e7cc9b&language=vi-VN&sort_by=popularity.desc&vote_count.gte=100&page=\(currentPage)"
        guard let url = URL(string: urlString) else { return }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            struct Resp: Codable { let results: [MovieResult] }
            struct MovieResult: Codable {
                let id: Int; let title: String?; let overview: String
                let poster_path: String?; let backdrop_path: String?
                let vote_average: Double; let release_date: String?
                let genre_ids: [Int]?; let popularity: Double?
                let vote_count: Int?; let original_language: String?
            }
            let response = try JSONDecoder().decode(Resp.self, from: data)
            await MainActor.run {
                hotMovies = response.results.map { m in
                    Movie(id: m.id, title: m.title ?? "Unknown", overview: m.overview, posterPath: m.poster_path, backdropPath: m.backdrop_path, voteAverage: m.vote_average, releaseDate: m.release_date, genreIds: m.genre_ids, originalTitle: m.title, popularity: m.popularity, voteCount: m.vote_count, adult: false, originalLanguage: m.original_language, mediaType: "movie")
                }
            }
        } catch { print("Hot movies error: \(error)") }
    }

    func loadTrendingActors() async {
        let urlString = "https://api.themoviedb.org/3/movie/popular?api_key=b6be36c1c5788565fec6a24811e7cc9b&language=vi-VN&page=1"
        guard let url = URL(string: urlString) else { return }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            struct MovieResponse: Codable { let results: [MovieResult] }
            struct MovieResult: Codable { let id: Int; let title: String?; let genre_ids: [Int]? }
            let response = try JSONDecoder().decode(MovieResponse.self, from: data)
            var actorIds: Set<Int> = []
            var actorsList: [Actor] = []

            for movie in response.results.prefix(5) {
                let creditsURL = "https://api.themoviedb.org/3/movie/\(movie.id)/credits?api_key=b6be36c1c5788565fec6a24811e7cc9b&language=vi-VN"
                guard let creditsUrl = URL(string: creditsURL) else { continue }
                let (creditsData, _) = try await URLSession.shared.data(from: creditsUrl)
                struct CreditsResponse: Codable { let cast: [CastResult] }
                struct CastResult: Codable { let id: Int; let name: String; let profile_path: String?; let known_for_department: String?; let popularity: Double? }
                let credits = try JSONDecoder().decode(CreditsResponse.self, from: creditsData)
                for cast in credits.cast.prefix(5) {
                    if cast.known_for_department == "Acting" && !actorIds.contains(cast.id) {
                        actorIds.insert(cast.id)
                        actorsList.append(Actor(id: cast.id, name: cast.name, character: nil, profilePath: cast.profile_path, biography: nil, birthday: nil, placeOfBirth: nil, knownForDepartment: cast.known_for_department))
                    }
                    if actorsList.count >= 21 { break }
                }
                if actorsList.count >= 21 { break }
            }
            await MainActor.run { trendingActors = actorsList }
        } catch { print("Trending actors error: \(error)") }
    }

    func performSearch() async {
        print("performSearch: mode=\(searchMode) query='\(vm.query)'")
        if searchMode == .movies {
            await vm.search()
        } else {
            guard vm.query.count >= 2 else { actors = []; return }
            let query = vm.query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? vm.query
            let urlString = "https://api.themoviedb.org/3/search/person?api_key=b6be36c1c5788565fec6a24811e7cc9b&language=vi-VN&query=\(query)"
            guard let url = URL(string: urlString) else { return }
            do {
                let (data, _) = try await URLSession.shared.data(from: url)
                struct PersonResponse: Codable { let results: [PersonResult] }
                struct PersonResult: Codable { let id: Int; let name: String; let profile_path: String?; let known_for_department: String? }
                let response = try JSONDecoder().decode(PersonResponse.self, from: data)
                await MainActor.run {
                    actors = response.results.map { Actor(id: $0.id, name: $0.name, character: nil, profilePath: $0.profile_path, biography: nil, birthday: nil, placeOfBirth: nil, knownForDepartment: $0.known_for_department) }
                }
            } catch { print("Search actors error: \(error)") }
        }
    }

    // MARK: - Filter Functions
    func resetFilter() {
        filterTask?.cancel()
        filterTask = nil
        filterType = .all
        filterCountries = []
        filterGenres = []
        filterAnimeGenres = []
        filterYear = .all
        filterActorText = ""
        filterResults = []
        filterError = nil
        filterHasRun = false
        yearInputText = ""
        showHotHits = true
        filterLoading = false
        filterLoadingText = ""
    }

    func hasAnyCondition() -> Bool {
        if filterType != .all { return true }
        if !filterCountries.isEmpty { return true }
        if !filterGenres.isEmpty { return true }
        if !filterAnimeGenres.isEmpty { return true }
        if filterYear != .all { return true }
        if filterType != .anime && !filterActorText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        return false
    }

    func startFilter() {
        // Cancel task cũ nếu có
        filterTask?.cancel()
        filterError = nil
        guard hasAnyCondition() else {
            filterError = "Vui lòng chọn điều kiện lọc"
            filterHasRun = false
            filterResults = []
            return
        }
        filterLoading = true
        filterHasRun = true
        showHotHits = false
        filterTask = Task {
            await runFilter()
            if !Task.isCancelled {
                await MainActor.run {
                    filterLoading = false
                    filterLoadingText = ""
                }
            }
        }
    }

    func runFilter() async {
        if filterType == .anime {
            await runAnimeFilter()
            return
        }

        var actorId: Int? = nil
        let trimmedActor = filterActorText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedActor.isEmpty {
            actorId = await findPersonID(name: trimmedActor)
            if actorId == nil {
                await MainActor.run {
                    filterResults = []
                    filterError = "Không tìm thấy diễn viên: \(trimmedActor)"
                }
                return
            }
        }

        var combined: [Movie] = []
        let types: [FilterType]
        if filterType == .all {
            types = [.movie, .tv]
        } else {
            types = [filterType]
        }

        for t in types {
            if Task.isCancelled { return }
            let movies = await discoverMovies(type: t, actorId: actorId)
            combined.append(contentsOf: movies)
        }

        var seen = Set<Int>()
        let unique = combined.filter { seen.insert($0.id).inserted }

        if Task.isCancelled { return }
        await MainActor.run {
            filterResults = unique
        }
    }

    // MARK: - Anime Filter via AniList + TMDB mapping
    func runAnimeFilter() async {
    await MainActor.run { filterLoadingText = "Đang tìm anime..." }

    let anilistGenres = filterAnimeGenres.compactMap { $0.anilistGenre }
    let anilistTags = filterAnimeGenres.compactMap { $0.anilistTag }
    let year: Int? = {
        if case .specific(let y) = filterYear { return y }
        return nil
    }()

    let animeList = await fetchAniList(genres: anilistGenres, tags: anilistTags, year: year)
    if Task.isCancelled { return }

    await MainActor.run { filterLoadingText = "Đang tải thông tin phim..." }

    var mapped: [Movie] = []
    var seen = Set<Int>()

    for anime in animeList {
        if Task.isCancelled { return }
        if let tmdbMovie = await mapAniListToTMDB(anime: anime) {
            if seen.insert(tmdbMovie.id).inserted {
                mapped.append(tmdbMovie)
            }
        }
        try? await Task.sleep(nanoseconds: 100_000_000)
    }

    if Task.isCancelled { return }
    await MainActor.run {
        filterResults = mapped
    }
}

    struct AniListMedia: Codable {
        let id: Int
        let title: AniListTitle?
        let coverImage: AniListCover?
        let startDate: AniListDate?
        let episodes: Int?
        let format: String?
        let description: String?
        let averageScore: Int?
        let popularity: Int?
    }
    struct AniListTitle: Codable {
        let romaji: String?
        let english: String?
        let native: String?
    }
    struct AniListCover: Codable {
        let large: String?
        let medium: String?
    }
    struct AniListDate: Codable {
        let year: Int?
        let month: Int?
        let day: Int?
    }

    func fetchAniList(genres: [String], tags: [String], year: Int?) async -> [AniListMedia] {
    let url = URL(string: "https://graphql.anilist.co")!
    var variables: [String: Any] = ["page": 1, "perPage": 20]
    if !genres.isEmpty { variables["genres"] = genres }
    if !tags.isEmpty { variables["tags"] = tags }
    if let y = year { variables["year"] = y }

    let query = """
    query ($page: Int, $perPage: Int, $genres: [String], $tags: [String], $year: Int) {
      Page(page: $page, perPage: $perPage) {
        media(type: ANIME, genre_in: $genres, tag_in: $tags, seasonYear: $year, sort: [POPULARITY_DESC]) {
          id
          title { romaji english native }
          coverImage { large medium }
          startDate { year month day }
          episodes
          format
          description
          averageScore
          popularity
        }
      }
    }
    """
    let body: [String: Any] = ["query": query, "variables": variables]
    guard let jsonData = try? JSONSerialization.data(withJSONObject: body) else { return [] }
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = jsonData
    do {
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode >= 400 {
            print("AniList HTTP \(http.statusCode)")
            if let bodyStr = String(data: data, encoding: .utf8) {
                print("AniList body: \(bodyStr.prefix(500))")
            }
            return []
        }
        if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
           let dataDict = json["data"] as? [String: Any],
           let pageDict = dataDict["Page"] as? [String: Any],
           let mediaArr = pageDict["media"] as? [[String: Any]] {
            let mediaData = try JSONSerialization.data(withJSONObject: mediaArr)
            let decoded = try JSONDecoder().decode([AniListMedia].self, from: mediaData)
            print("AniList returned \(decoded.count) results")
            return decoded
        }
    } catch {
        print("AniList error: \(error)")
    }
    return []
}

    func mapAniListToTMDB(anime: AniListMedia) async -> Movie? {
        let titleEnglish = anime.title?.english
        let titleRomaji = anime.title?.romaji
        let title = (titleEnglish?.isEmpty == false ? titleEnglish : titleRomaji) ?? ""
        guard !title.isEmpty else { return nil }

        let year = anime.startDate?.year
        let isMovie = anime.format == "MOVIE"

        let encoded = title.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? title
        var urlString: String
        if isMovie {
            urlString = "https://api.themoviedb.org/3/search/movie?api_key=b6be36c1c5788565fec6a24811e7cc9b&language=vi-VN&query=\(encoded)"
        } else {
            urlString = "https://api.themoviedb.org/3/search/tv?api_key=b6be36c1c5788565fec6a24811e7cc9b&language=vi-VN&query=\(encoded)"
        }
        if let y = year {
            if isMovie {
                urlString += "&year=\(y)"
            } else {
                urlString += "&first_air_date_year=\(y)"
            }
        }
        guard let url = URL(string: urlString) else { return nil }
        do {
            guard let data = await tmdbGetData(url: url) else { return nil }
            if isMovie {
                struct Resp: Codable { let results: [MovieResult] }
                struct MovieResult: Codable {
                    let id: Int; let title: String?; let overview: String?
                    let poster_path: String?; let backdrop_path: String?
                    let vote_average: Double?; let release_date: String?
                    let genre_ids: [Int]?; let popularity: Double?
                    let vote_count: Int?; let original_language: String?
                }
                let response = try JSONDecoder().decode(Resp.self, from: data)
                guard let first = response.results.first else { return nil }
                return Movie(id: first.id, title: first.title ?? title, overview: first.overview ?? "", posterPath: first.poster_path, backdropPath: first.backdrop_path, voteAverage: first.vote_average ?? 0, releaseDate: first.release_date, genreIds: first.genre_ids, originalTitle: first.title, popularity: first.popularity, voteCount: first.vote_count, adult: false, originalLanguage: first.original_language, mediaType: "movie")
            } else {
                struct Resp: Codable { let results: [TVResult] }
                struct TVResult: Codable {
                    let id: Int; let name: String?; let overview: String?
                    let poster_path: String?; let backdrop_path: String?
                    let vote_average: Double?; let first_air_date: String?
                    let genre_ids: [Int]?; let popularity: Double?
                    let vote_count: Int?; let original_language: String?
                }
                let response = try JSONDecoder().decode(Resp.self, from: data)
                guard let first = response.results.first else { return nil }
                return Movie(id: first.id, title: first.name ?? title, overview: first.overview ?? "", posterPath: first.poster_path, backdropPath: first.backdrop_path, voteAverage: first.vote_average ?? 0, releaseDate: first.first_air_date, genreIds: first.genre_ids, originalTitle: first.name, popularity: first.popularity, voteCount: first.vote_count, adult: false, originalLanguage: first.original_language, mediaType: "tv")
            }
        } catch {
            print("TMDB map error for \(title): \(error)")
            return nil
        }
    }

    func findPersonID(name: String) async -> Int? {
        let query = name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? name
        let urlString = "https://api.themoviedb.org/3/search/person?api_key=b6be36c1c5788565fec6a24811e7cc9b&language=vi-VN&query=\(query)"
        guard let url = URL(string: urlString) else { return nil }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            struct PersonResponse: Codable { let results: [PersonResult] }
            struct PersonResult: Codable { let id: Int }
            let response = try JSONDecoder().decode(PersonResponse.self, from: data)
            return response.results.first?.id
        } catch {
            print("Find person error: \(error)")
            return nil
        }
    }

    // MARK: - TMDB request có retry khi 429
    func tmdbGetData(url: URL) async -> Data? {
        for attempt in 0..<2 {
            do {
                let (data, response) = try await URLSession.shared.data(from: url)
                if let http = response as? HTTPURLResponse {
                    if http.statusCode == 429 {
                        print("TMDB 429 rate limit, attempt \(attempt + 1)")
                        if attempt == 0 {
                            try? await Task.sleep(nanoseconds: 1_500_000_000)
                            continue
                        } else {
                            await MainActor.run {
                                filterError = "TMDB đang giới hạn tốc độ, vui lòng thử lại sau vài giây"
                            }
                            return nil
                        }
                    }
                    if http.statusCode >= 400 {
                        print("TMDB HTTP \(http.statusCode)")
                        return nil
                    }
                }
                return data
            } catch {
                print("TMDB request error: \(error)")
                if attempt == 0 {
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    continue
                }
                return nil
            }
        }
        return nil
    }

    func discoverMovies(type: FilterType, actorId: Int?) async -> [Movie] {
        var base = "https://api.themoviedb.org/3/discover/"
        let isTV: Bool
        switch type {
        case .movie: base += "movie"; isTV = false
        case .tv: base += "tv"; isTV = true
        case .anime: base += "tv"; isTV = true
        case .animation: base += "movie"; isTV = false
        case .documentary: base += "movie"; isTV = false
        case .tvMovie: base += "movie"; isTV = false
        case .all: base += "movie"; isTV = false
        }
        var params: [String] = [
            "api_key=b6be36c1c5788565fec6a24811e7cc9b",
            "language=vi-VN",
            "sort_by=popularity.desc",
            "vote_count.gte=10",
            "page=1"
        ]
        if type != .anime {
            if !filterGenres.isEmpty {
                let ids = filterGenres.map { String($0.tmdbID) }.joined(separator: ",")
                params.append("with_genres=\(ids)")
            }
            if !filterCountries.isEmpty {
                let codes = filterCountries.map { $0.code }.joined(separator: ",")
                params.append("with_origin_country=\(codes)")
            }
            if type == .animation {
                params.append("with_genres=16")
            } else if type == .documentary {
                params.append("with_genres=99")
            } else if type == .tvMovie {
                params.append("with_genres=10770")
            }
        }
        if let aid = actorId {
            params.append("with_people=\(aid)")
        }
        switch filterYear {
        case .all: break
        case .before2000: params.append("primary_release_date.lte=1999-12-31")
        case .specific(let y):
            if isTV {
                params.append("first_air_date_year=\(y)")
            } else {
                params.append("primary_release_year=\(y)")
            }
        }
        let urlString = base + "?" + params.joined(separator: "&")
        guard let url = URL(string: urlString) else { return [] }
        guard let data = await tmdbGetData(url: url) else {
            print("Discover returned nil for URL: \(urlString)")
            return []
        }
        do {
            if isTV {
                struct Resp: Codable { let results: [TVResult] }
                struct TVResult: Codable {
                    let id: Int; let name: String?; let overview: String?
                    let poster_path: String?; let backdrop_path: String?
                    let vote_average: Double?; let first_air_date: String?
                    let genre_ids: [Int]?; let popularity: Double?
                    let vote_count: Int?; let original_language: String?
                }
                let response = try JSONDecoder().decode(Resp.self, from: data)
                return response.results.map { m in
                    Movie(id: m.id, title: m.name ?? "Unknown", overview: m.overview ?? "", posterPath: m.poster_path, backdropPath: m.backdrop_path, voteAverage: m.vote_average ?? 0, releaseDate: m.first_air_date, genreIds: m.genre_ids, originalTitle: m.name, popularity: m.popularity, voteCount: m.vote_count, adult: false, originalLanguage: m.original_language, mediaType: "tv")
                }
            } else {
                struct Resp: Codable { let results: [MovieResult] }
                struct MovieResult: Codable {
                    let id: Int; let title: String?; let overview: String?
                    let poster_path: String?; let backdrop_path: String?
                    let vote_average: Double?; let release_date: String?
                    let genre_ids: [Int]?; let popularity: Double?
                    let vote_count: Int?; let original_language: String?
                }
                let response = try JSONDecoder().decode(Resp.self, from: data)
                return response.results.map { m in
                    Movie(id: m.id, title: m.title ?? "Unknown", overview: m.overview ?? "", posterPath: m.poster_path, backdropPath: m.backdrop_path, voteAverage: m.vote_average ?? 0, releaseDate: m.release_date, genreIds: m.genre_ids, originalTitle: m.title, popularity: m.popularity, voteCount: m.vote_count, adult: false, originalLanguage: m.original_language, mediaType: "movie")
                }
            }
        } catch {
            print("Discover decode error: \(error)")
            return []
        }
    }
}

// MARK: - Filter Models
enum FilterType: Hashable, CaseIterable {
    case all, movie, tv, anime, animation, documentary, tvMovie
    var displayName: String {
        switch self {
        case .all: return "Tất cả"
        case .movie: return "Phim lẻ"
        case .tv: return "Phim bộ"
        case .anime: return "Anime"
        case .animation: return "Hoạt hình"
        case .documentary: return "Tài liệu"
        case .tvMovie: return "Phim truyền hình"
        }
    }
}

enum FilterCountry: Hashable, CaseIterable {
    case kr, cn, jp, us, usuk, gb, vn, th, fr, de, it, es, india, au, ca, ru, mx, br, ph, id, tw, hk
    var code: String {
        switch self {
        case .kr: return "KR"
        case .cn: return "CN"
        case .jp: return "JP"
        case .us: return "US"
        case .usuk: return "US,GB"
        case .gb: return "GB"
        case .vn: return "VN"
        case .th: return "TH"
        case .fr: return "FR"
        case .de: return "DE"
        case .it: return "IT"
        case .es: return "ES"
        case .india: return "IN"
        case .au: return "AU"
        case .ca: return "CA"
        case .ru: return "RU"
        case .mx: return "MX"
        case .br: return "BR"
        case .ph: return "PH"
        case .id: return "ID"
        case .tw: return "TW"
        case .hk: return "HK"
        }
    }
    var displayName: String {
        switch self {
        case .kr: return "Hàn Quốc"
        case .cn: return "Trung Quốc"
        case .jp: return "Nhật Bản"
        case .us: return "Mỹ"
        case .usuk: return "US / UK"
        case .gb: return "Anh"
        case .vn: return "Việt Nam"
        case .th: return "Thái Lan"
        case .fr: return "Pháp"
        case .de: return "Đức"
        case .it: return "Ý"
        case .es: return "Tây Ban Nha"
        case .india: return "Ấn Độ"
        case .au: return "Úc"
        case .ca: return "Canada"
        case .ru: return "Nga"
        case .mx: return "Mexico"
        case .br: return "Brazil"
        case .ph: return "Philippines"
        case .id: return "Indonesia"
        case .tw: return "Đài Loan"
        case .hk: return "Hồng Kông"
        }
    }
}

enum FilterGenre: Hashable, CaseIterable {
    case action, adventure, animation, comedy, crime, documentary, drama, family, fantasy, history, horror, music, mystery, romance, scifi, tvMovie, thriller, war, western
    var tmdbID: Int {
        switch self {
        case .action: return 28
        case .adventure: return 12
        case .animation: return 16
        case .comedy: return 35
        case .crime: return 80
        case .documentary: return 99
        case .drama: return 18
        case .family: return 10751
        case .fantasy: return 14
        case .history: return 36
        case .horror: return 27
        case .music: return 10402
        case .mystery: return 9648
        case .romance: return 10749
        case .scifi: return 878
        case .tvMovie: return 10770
        case .thriller: return 53
        case .war: return 10752
        case .western: return 37
        }
    }
    var displayName: String {
        switch self {
        case .action: return "Hành động"
        case .adventure: return "Phiêu lưu"
        case .animation: return "Hoạt hình"
        case .comedy: return "Hài"
        case .crime: return "Hình sự"
        case .documentary: return "Tài liệu"
        case .drama: return "Chính kịch"
        case .family: return "Gia đình"
        case .fantasy: return "Giả tượng"
        case .history: return "Lịch sử"
        case .horror: return "Kinh dị"
        case .music: return "Nhạc"
        case .mystery: return "Bí ẩn"
        case .romance: return "Tình cảm"
        case .scifi: return "Viễn tưởng"
        case .tvMovie: return "Phim truyền hình"
        case .thriller: return "Gây cấn"
        case .war: return "Chiến tranh"
        case .western: return "Miền Tây"
        }
    }
}

enum AnimeGenre: Hashable, CaseIterable {
    case action, adventure, boysLove, coTrang, comedy, demons, drama, ecchi, fantasy, game, harem, historical, horror, josei, kids, magic, martialArts, mecha, military, music, mystery, parody, police, psychological, romance, samurai, school, scifi, seinen, shoujo, shoujoAi, shounen, shounenAi, sliceOfLife, space, sports, superPower, supernatural, suspense, thriller, vampire, yaoi, yuri
    var displayName: String {
        switch self {
        case .action: return "Action"
        case .adventure: return "Adventure"
        case .boysLove: return "Boys Love"
        case .coTrang: return "Cổ Trang"
        case .comedy: return "Comedy"
        case .demons: return "Demons"
        case .drama: return "Drama"
        case .ecchi: return "Ecchi"
        case .fantasy: return "Fantasy"
        case .game: return "Game"
        case .harem: return "Harem"
        case .historical: return "Historical"
        case .horror: return "Horror"
        case .josei: return "Josei"
        case .kids: return "Kids"
        case .magic: return "Magic"
        case .martialArts: return "Martial Arts"
        case .mecha: return "Mecha"
        case .military: return "Military"
        case .music: return "Music"
        case .mystery: return "Mystery"
        case .parody: return "Parody"
        case .police: return "Police"
        case .psychological: return "Psychological"
        case .romance: return "Romance"
        case .samurai: return "Samurai"
        case .school: return "School"
        case .scifi: return "Sci-Fi"
        case .seinen: return "Seinen"
        case .shoujo: return "Shoujo"
        case .shoujoAi: return "Shoujo Ai"
        case .shounen: return "Shounen"
        case .shounenAi: return "Shounen Ai"
        case .sliceOfLife: return "Slice of Life"
        case .space: return "Space"
        case .sports: return "Sports"
        case .superPower: return "Super Power"
        case .supernatural: return "Supernatural"
        case .suspense: return "Suspense"
        case .thriller: return "Thriller"
        case .vampire: return "Vampire"
        case .yaoi: return "Yaoi"
        case .yuri: return "Yuri"
        }
    }
    var anilistGenre: String? {
        switch self {
        case .action: return "Action"
        case .adventure: return "Adventure"
        case .comedy: return "Comedy"
        case .drama: return "Drama"
        case .ecchi: return "Ecchi"
        case .fantasy: return "Fantasy"
        case .horror: return "Horror"
        case .mecha: return "Mecha"
        case .music: return "Music"
        case .mystery: return "Mystery"
        case .psychological: return "Psychological"
        case .romance: return "Romance"
        case .scifi: return "Sci-Fi"
        case .sliceOfLife: return "Slice of Life"
        case .sports: return "Sports"
        case .supernatural: return "Supernatural"
        case .thriller: return "Thriller"
        case .suspense: return "Thriller"
        default: return nil
        }
    }
    var anilistTag: String? {
        switch self {
        case .boysLove: return "Boys Love"
        case .shounenAi: return "Boys Love"
        case .yaoi: return "Boys Love"
        case .shoujoAi: return "Girls Love"
        case .yuri: return "Girls Love"
        case .harem: return "Harem"
        case .historical: return "Historical"
        case .coTrang: return "Historical"
        case .josei: return "Josei"
        case .kids: return "Kids"
        case .martialArts: return "Martial Arts"
        case .military: return "Military"
        case .police: return "Police"
        case .parody: return "Parody"
        case .samurai: return "Samurai"
        case .school: return "School"
        case .seinen: return "Seinen"
        case .shoujo: return "Shoujo"
        case .shounen: return "Shounen"
        case .space: return "Space"
        case .superPower: return "Super Power"
        case .vampire: return "Vampire"
        case .demons: return "Demons"
        case .game: return "Game"
        case .magic: return "Magic"
        default: return nil
        }
    }
}

enum FilterYear: Hashable {
    case all
    case before2000
    case specific(Int)
    var displayName: String {
        switch self {
        case .all: return "Tất cả"
        case .before2000: return "Trước 2000"
        case .specific(let y): return "\(y)"
        }
    }
}

// MARK: - Liquid Glass Chip
struct LiquidGlassChip: View {
    let text: String
    let tint: Color

    var body: some View {
        ZStack {
            Capsule()
                .fill(
                    LinearGradient(
                        colors: [
                            tint.opacity(0.28),
                            tint.opacity(0.10),
                            Color.white.opacity(0.05)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .background(
                    Capsule().fill(.ultraThinMaterial.opacity(0.5))
                )
            Capsule()
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.55), Color.white.opacity(0.0)],
                        startPoint: .top,
                        endPoint: .center
                    )
                )
                .blendMode(.screen)
                .padding(.top, 0.5)
                .padding(.horizontal, 4)
                .frame(height: 10)
                .frame(maxHeight: .infinity, alignment: .top)
                .allowsHitTesting(false)
            Capsule()
                .stroke(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.75),
                            tint.opacity(0.55),
                            Color.white.opacity(0.15)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.9
                )
            Text(text)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
        }
        .fixedSize(horizontal: true, vertical: false)
        .shadow(color: tint.opacity(0.35), radius: 6, x: 0, y: 3)
        .shadow(color: .black.opacity(0.25), radius: 2, x: 0, y: 1)
    }
}

// MARK: - Movie Card View (tái sử dụng)
struct MovieCardView: View {
    let movie: Movie
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                CachedAsyncImage(url: movie.posterURL)
                    .aspectRatio(2/3, contentMode: .fill)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .shadow(color: .black.opacity(0.3), radius: 3)
                    .overlay(RoundedRectangle(cornerRadius: 8).fill(Color(white: 0.12)).opacity(movie.posterURL == nil ? 1 : 0))
                Text(movie.title).font(.system(size: 9, weight: .medium)).foregroundColor(.white).lineLimit(2)
                HStack(spacing: 2) {
                    Image(systemName: "star.fill").font(.system(size: 7)).foregroundColor(.yellow)
                    Text(movie.ratingText).font(.system(size: 8)).foregroundColor(.gray)
                }
            }
        }
    }
}

// MARK: - Emmew Chat View
struct EmmewChatView: View {
    let movies: [Movie]
    @State private var messages: [(text: String, movies: [Movie], isUser: Bool)] = []
    @State private var input = ""
    @State private var isThinking = false
    @State private var selectedMovie: Movie?
    @Environment(\.dismiss) var dismiss
    @FocusState private var chatFocused: Bool

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea().onTapGesture { chatFocused = false }
                VStack(spacing: 0) {
                    ScrollView {
                        LazyVStack(spacing: 16) {
                            ForEach(messages.indices, id: \.self) { index in
                                VStack(alignment: .leading, spacing: 10) {
                                    Text(messages[index].text)
                                        .font(.system(size: 13))
                                        .foregroundColor(messages[index].isUser ? .black : .white)
                                        .padding(12)
                                        .background(messages[index].isUser ? .white : Color.white.opacity(0.08))
                                        .clipShape(RoundedRectangle(cornerRadius: 14))

                                    if !messages[index].movies.isEmpty {
                                        VStack(spacing: 8) {
                                            ForEach(messages[index].movies.prefix(10)) { movie in
                                                Button {
                                                    selectedMovie = movie
                                                } label: {
                                                    HStack(spacing: 12) {
                                                        CachedAsyncImage(url: movie.posterURL)
                                                            .aspectRatio(2/3, contentMode: .fill)
                                                            .frame(width: 50, height: 75)
                                                            .clipShape(RoundedRectangle(cornerRadius: 8))

                                                        VStack(alignment: .leading, spacing: 4) {
                                                            Text(movie.title).font(.system(size: 13, weight: .medium)).foregroundColor(.white).lineLimit(2).multilineTextAlignment(.leading)
                                                            HStack(spacing: 4) {
                                                                Image(systemName: "star.fill").font(.system(size: 9)).foregroundColor(.yellow)
                                                                Text(movie.ratingText).font(.system(size: 10)).foregroundColor(.gray)
                                                                Text("•").font(.system(size: 10)).foregroundColor(.gray)
                                                                Text(movie.yearText).font(.system(size: 10)).foregroundColor(.gray)
                                                            }
                                                            Text("Xem ngay").font(.system(size: 9, weight: .bold)).foregroundColor(.black).padding(.horizontal, 10).padding(.vertical, 4).background(Capsule().fill(.white))
                                                        }
                                                        Spacer()
                                                    }
                                                    .padding(8)
                                                    .background(RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.05)))
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            if isThinking {
                                HStack(spacing: 4) {
                                    Circle().fill(.gray).frame(width: 6, height: 6)
                                    Circle().fill(.gray.opacity(0.7)).frame(width: 6, height: 6)
                                    Circle().fill(.gray.opacity(0.4)).frame(width: 6, height: 6)
                                }.padding()
                            }
                        }.padding()
                    }

                    HStack(spacing: 8) {
                        TextField("Hỏi Emmew...", text: $input)
                            .textFieldStyle(.plain)
                            .foregroundColor(.white)
                            .padding(10)
                            .background(RoundedRectangle(cornerRadius: 18).fill(.ultraThinMaterial.opacity(0.5)))
                            .focused($chatFocused)
                        Button { sendMessage() } label: {
                            Image(systemName: "arrow.up.circle.fill").font(.system(size: 28)).foregroundColor(.yellow)
                        }
                    }.padding()
                }
            }
            .navigationTitle("Emmew AI")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("Đóng") { dismiss() }.foregroundColor(.white) }
            }
            .fullScreenCover(item: $selectedMovie) { movie in MovieDetailView(movie: movie) }
        }
    }

    func sendMessage() {
        guard !input.isEmpty else { return }
        let question = input
        input = ""
        messages.append((text: question, movies: [], isUser: true))
        isThinking = true
        chatFocused = false

        Task {
            let aiResponse = await GeminiAPI.chat(question) ?? "Xin lỗi, Emmew chưa hiểu câu hỏi. Bạn thử hỏi lại nhé."
            let lowercased = question.lowercased()
            let movieId: Int
            let mediaType = "movie"
            if lowercased.contains("hành động") || lowercased.contains("action") { movieId = 98 }
            else if lowercased.contains("tình cảm") || lowercased.contains("lãng mạn") || lowercased.contains("romance") { movieId = 194 }
            else if lowercased.contains("kinh dị") || lowercased.contains("horror") { movieId = 274 }
            else if lowercased.contains("hài") || lowercased.contains("comedy") { movieId = 350 }
            else if lowercased.contains("hoạt hình") || lowercased.contains("anime") { movieId = 129 }
            else if lowercased.contains("viễn tưởng") || lowercased.contains("sci-fi") { movieId = 157336 }
            else { movieId = 162 }

            let similar = (try? await APIService.shared.similar(movieId: movieId, mediaType: mediaType)) ?? movies
            await MainActor.run {
                messages.append((text: aiResponse, movies: similar, isUser: false))
                isThinking = false
            }
        }
    }
}

// MARK: - Gemini AI API
struct GeminiAPI {
    static let encodedKey = "QVEuQWI4Uk42SzJRWjF1ck1ENVdUTkN2a3JXYmkyTlBTMTJlX2lzTFVTa1BkZkh0ajRkZ0E="
    static var apiKey: String {
        if let data = Data(base64Encoded: encodedKey), let key = String(data: data, encoding: .utf8) { return key }
        return ""
    }

    static func chat(_ message: String, context: String = "") async -> String? {
        let urlString = "https://generativelanguage.googleapis.com/v1beta/models/gemini-1.5-flash:generateContent?key=\(apiKey)"
        guard let url = URL(string: urlString) else { return nil }
        let prompt = "Bạn là Emmew, trợ lý xem phim thân thiện. Trả lời ngắn gọn, hữu ích, không dùng emoji.\n\nCâu hỏi: \(message)"
        let body: [String: Any] = ["contents": [["parts": [["text": prompt]]]]]
        guard let jsonData = try? JSONSerialization.data(withJSONObject: body) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = jsonData
        do {
            let (data, _) = try await URLSession.shared.data(for: request)
            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
               let candidates = json["candidates"] as? [[String: Any]],
               let first = candidates.first,
               let content = first["content"] as? [String: Any],
               let parts = content["parts"] as? [[String: Any]],
               let text = parts.first?["text"] as? String { return text }
        } catch { print("Gemini error: \(error)") }
        return nil
    }
}

// MARK: - Visual Effect Blur (UIKit bridge)
struct VisualEffectBlur: UIViewRepresentable {
    var blurStyle: UIBlurEffect.Style
    func makeUIView(context: Context) -> UIVisualEffectView { let view = UIVisualEffectView(effect: UIBlurEffect(style: blurStyle)); return view }
    func updateUIView(_ uiView: UIVisualEffectView, context: Context) { uiView.effect = UIBlurEffect(style: blurStyle) }
}

// FlowLayout helper
struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        var width: CGFloat = 0, height: CGFloat = 0, lineWidth: CGFloat = 0, lineHeight: CGFloat = 0
        for size in sizes {
            if lineWidth + size.width + spacing > proposal.width ?? 320 {
                width = max(width, lineWidth); height += lineHeight + spacing; lineWidth = size.width + spacing; lineHeight = size.height
            } else { lineWidth += size.width + spacing; lineHeight = max(lineHeight, size.height) }
        }
        width = max(width, lineWidth); height += lineHeight
        return CGSize(width: width, height: height)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        var x = bounds.minX, y = bounds.minY, lineHeight: CGFloat = 0
        for (i, subview) in subviews.enumerated() {
            if x + sizes[i].width > bounds.maxX { x = bounds.minX; y += lineHeight + spacing; lineHeight = 0 }
            subview.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += sizes[i].width + spacing
            lineHeight = max(lineHeight, sizes[i].height)
        }
    }
}