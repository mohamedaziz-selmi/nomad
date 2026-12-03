import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:nomad_core/nomad_core.dart';

import '../data/care_models.dart';

/// What a saying can be about. A moment has several; a saying fits some.
enum IrohTopic {
  // The journey.
  preparing,
  travelling,
  lastDay,
  homeAgain,
  noJourney,

  // Where the person is in the app.
  journeyTab,
  care,
  bookings,
  events,
  groups,
  feedback,
  me,

  // Care, and what just happened.
  careEmpty,
  noContact,
  medicine,
  breathe,
  planned,

  // The hour, and how they feel.
  lateNight,
  morning,
  comfort,
}

/// What Iroh can see when he chooses his words: the hour, where the person is,
/// their journey, their Care record and the last thing he did for them.
@immutable
class IrohMoment {
  const IrohMoment({required this.now, this.place, this.journey, this.record, this.lastTool, this.upset = false});

  final DateTime now;

  /// The tab in front ([ShellHost.place]); null outside the shell.
  final String? place;
  final JourneySnapshot? journey;
  final CareRecord? record;
  final String? lastTool;

  /// They said they feel low, tired, lost or worried.
  final bool upset;

  /// Topics for this moment, each with how strongly it should steer the choice.
  Map<IrohTopic, int> get topics {
    final out = <IrohTopic, int>{};
    void add(IrohTopic t, int w) => out[t] = max(out[t] ?? 0, w);

    if (upset) add(IrohTopic.comfort, 8);
    switch (lastTool) {
      case 'care_log_dose' || 'care_add_medicine':
        add(IrohTopic.medicine, 6);
      case 'care_breathing':
        add(IrohTopic.breathe, 6);
      case 'journey_add_stop':
        add(IrohTopic.planned, 6);
    }

    final h = now.hour;
    if (h < 5 || h >= 23) add(IrohTopic.lateNight, 5);
    if (h >= 5 && h < 10) add(IrohTopic.morning, 2);

    // Where they are steers most; the journey matters everywhere, more on its tab.
    final onJourney = place == null || place == 'journey';
    switch (place) {
      case 'journey':
        add(IrohTopic.journeyTab, 2);
      case 'care':
        add(IrohTopic.care, 4);
        final r = record;
        if (r != null && r.isEmpty) add(IrohTopic.careEmpty, 5);
        if (r != null && !r.isEmpty && r.contacts.isEmpty) add(IrohTopic.noContact, 5);
      case 'bookings':
        add(IrohTopic.bookings, 4);
      case 'events':
        add(IrohTopic.events, 4);
      case 'groups':
        add(IrohTopic.groups, 4);
      case 'feedback':
        add(IrohTopic.feedback, 4);
      case 'profile':
        add(IrohTopic.me, 4);
    }
    final j = journey;
    if (j != null) {
      final w = onJourney ? 4 : 3;
      switch (j.state) {
        case JourneyState.preparing:
          add(IrohTopic.preparing, w);
        case JourneyState.travelling:
          final last = j.lastDay;
          final today = DateTime(now.year, now.month, now.day);
          add(last != null && !today.isBefore(last) ? IrohTopic.lastDay : IrohTopic.travelling, w);
        case JourneyState.completed:
          add(IrohTopic.homeAgain, w);
        case JourneyState.none || JourneyState.firstLaunch:
          if (onJourney) add(IrohTopic.noJourney, 2);
      }
    }
    return out;
  }

  /// One line for the online model, so its words fit the moment too.
  String describe() {
    final parts = <String>[
      if (place != null) 'They are on the ${place == 'profile' ? 'Me' : place} screen.',
      switch (journey?.state) {
        JourneyState.preparing => 'Their journey starts within two days.',
        JourneyState.travelling => 'They are travelling now${_where()}.',
        JourneyState.completed => 'They just came back from a journey.',
        _ => '',
      },
    ];
    return parts.where((p) => p.isNotEmpty).join(' ');
  }

  String _where() {
    final p = journey?.places ?? const [];
    return p.isEmpty ? '' : ' (${p.join(', ')})';
  }
}

@immutable
class IrohSaying {
  const IrohSaying(this.text, this.about);

  final String text;

  /// Empty: fits anywhere.
  final Set<IrohTopic> about;
}

/// Uncle Iroh's sayings, written for NOMAD in his spirit (tea, patience,
/// kindness, the road), not lines from the show. Add to [sayings] freely:
/// each one only needs the topics it fits.
class IrohWisdom {
  IrohWisdom({Random? random, List<int> recent = const []}) : _random = random ?? Random(), _recent = [...recent];

  final Random _random;
  final List<int> _recent;

  /// Indexes of the last sayings given, newest last (kept between openings).
  List<int> get recent => List.unmodifiable(_recent);

  static const remember = 12;

  static const _timed = {IrohTopic.lateNight, IrohTopic.morning};

  static const sayings = <IrohSaying>[
    // Anywhere.
    IrohSaying('There are few troubles a warm cup of tea cannot make a little smaller.', {}),
    IrohSaying('Patience is not the waiting. It is how you behave while you wait.', {}),
    IrohSaying('When the road is unclear, slow down. Clarity prefers a calm traveller.', {}),
    IrohSaying('Kindness to strangers is the best travel insurance there is.', {}),
    IrohSaying('Pride is heavy luggage. Leave it at the door and walk lighter.', {}),
    IrohSaying('A mistake on the road is only the seasoning of a good story.', {}),
    IrohSaying('Getting lost is just another way of seeing the city.', {IrohTopic.travelling}),

    // The journey.
    IrohSaying('Pack lightly, and leave room for what the road will give you.', {IrohTopic.preparing}),
    IrohSaying('The night before a journey is for tea and early sleep, not for worry.', {
      IrohTopic.preparing,
      IrohTopic.lateNight,
    }),
    IrohSaying('A good plan is like good tea: prepare it with care, then let it steep.', {
      IrohTopic.preparing,
      IrohTopic.planned,
    }),
    IrohSaying('Walk slowly enough to see the place you came all this way to see.', {IrohTopic.travelling}),
    IrohSaying('A missed train is only the road suggesting a different tea house.', {
      IrohTopic.travelling,
      IrohTopic.bookings,
    }),
    IrohSaying('Every city keeps a quiet corner. Find it, and sit for a while.', {IrohTopic.travelling}),
    IrohSaying('The best stops are rarely the ones written in the plan.', {IrohTopic.travelling, IrohTopic.journeyTab}),
    IrohSaying('On the last day, do not rush. Finish a place the way you finish good tea: slowly.', {
      IrohTopic.lastDay,
    }),
    IrohSaying('Before you leave, sit somewhere you sat on the first day, and notice what changed in you.', {
      IrohTopic.lastDay,
    }),
    IrohSaying('Home tastes different after a journey. Let it.', {IrohTopic.homeAgain}),
    IrohSaying('Unpack the bag tomorrow. Tonight, remember.', {IrohTopic.homeAgain, IrohTopic.lateNight}),
    IrohSaying('An empty page is not a lack of plans. It is room for a good one.', {
      IrohTopic.noJourney,
      IrohTopic.journeyTab,
    }),
    IrohSaying('Not every day needs a destination. Some days are for resting the feet.', {IrohTopic.noJourney}),
    IrohSaying('A plan is a map, not a cage.', {IrohTopic.journeyTab, IrohTopic.planned}),
    IrohSaying('One stop at a time. Even long roads are walked that way.', {IrohTopic.planned}),

    // Care.
    IrohSaying('Looking after yourself is not weakness. Even the strongest fire needs fuel.', {IrohTopic.care}),
    IrohSaying('Write down what your body needs while you are calm, so others can help when you are not.', {
      IrohTopic.care,
      IrohTopic.careEmpty,
    }),
    IrohSaying('A medical card is a letter to a stranger who may one day help you. Write it kindly.', {
      IrohTopic.careEmpty,
    }),
    IrohSaying('Even the bravest traveller should leave one name to call.', {IrohTopic.noContact}),
    IrohSaying('Medicine on time, tea after. A sensible order of things.', {IrohTopic.medicine}),
    IrohSaying('Breathe in for the mountain, out for the sea. The rest can wait.', {
      IrohTopic.breathe,
      IrohTopic.comfort,
    }),

    // The other places in the app.
    IrohSaying('A ticket in the pocket frees the mind for the view.', {IrohTopic.bookings}),
    IrohSaying('Join the celebration. Strangers become friends faster where there is music.', {IrohTopic.events}),
    IrohSaying('Travelling together is learning to walk at someone else\'s pace, and liking it.', {IrohTopic.groups}),
    IrohSaying('Telling others what helped you is a kindness that travels further than you will.', {
      IrohTopic.feedback,
    }),
    IrohSaying('Knowing who you are is the first part of any journey.', {IrohTopic.me}),

    // The hour, and comfort.
    IrohSaying('It is late. The road will still be there in the morning; sleep.', {IrohTopic.lateNight}),
    IrohSaying('Morning tea first. Decisions after.', {IrohTopic.morning}),
    IrohSaying('Feeling lost is not the same as being lost. Let us find the next step together.', {IrohTopic.comfort}),
    IrohSaying('Tired feet are proof of a day well walked. Rest them without guilt.', {
      IrohTopic.comfort,
      IrohTopic.travelling,
    }),
    IrohSaying('Whatever happened today fits inside one cup of tea, and then another.', {IrohTopic.comfort}),
  ];

  /// A few of his own lines from the show (Avatar: The Last Airbender), given
  /// word for word when the person asks for a quote. Short, and only these:
  /// the lines belong to the show (fine for the course prototype, like its
  /// pictures and music; credits in the README). `comfort`: for a low moment.
  static const fromTheShow = <({String text, bool comfort})>[
    (text: "Sharing tea with a fascinating stranger is one of life's true delights.", comfort: false),
    (text: 'Failure is only the opportunity to begin again. Only this time, more wisely.', comfort: true),
    (
      text: 'In the darkest times, hope is something you give yourself. That is the meaning of inner strength.',
      comfort: true,
    ),
    (
      text: "Sometimes life is like this dark tunnel. You can't always see the light at the end of the tunnel, but if you just keep moving, you will come to a better place.",
      comfort: true,
    ),
    (
      text: 'While it is always best to believe in oneself, a little help from others can be a great blessing.',
      comfort: true,
    ),
    (
      text: 'It is important to draw wisdom from many different places. If you take it from only one place, it becomes rigid and stale.',
      comfort: false,
    ),
    (
      text: 'Pride is not the opposite of shame, but its source. True humility is the only antidote to shame.',
      comfort: false,
    ),
    (text: 'Life happens wherever you are, whether you make it or not.', comfort: false),
  ];

  final List<int> _quoted = [];

  /// One of [fromTheShow], not the last few given; a comforting one when [comfort].
  String quote({bool comfort = false}) {
    final all = [
      for (var i = 0; i < fromTheShow.length; i++)
        if (!comfort || fromTheShow[i].comfort) i,
    ];
    var pool = [
      for (final i in all)
        if (!_quoted.contains(i)) i,
    ];
    if (pool.isEmpty) {
      _quoted.clear();
      pool = all;
    }
    final i = pool[_random.nextInt(pool.length)];
    _quoted.add(i);
    return fromTheShow[i].text;
  }

  /// A saying for [moment]: the best fit, never one of the last [remember].
  IrohSaying pick(IrohMoment moment) {
    final topics = moment.topics;
    int score(IrohSaying s) => s.about.isEmpty ? 1 : s.about.fold(0, (sum, t) => sum + (topics[t] ?? 0));
    // "The night before…" only at night, "Morning tea…" only in the morning.
    bool fits(IrohSaying s) => s.about.intersection(_timed).every(topics.containsKey);
    final fitting = [
      for (var i = 0; i < sayings.length; i++)
        if (fits(sayings[i])) i,
    ];
    var pool = [
      for (final i in fitting)
        if (!_recent.contains(i)) i,
    ];
    if (pool.isEmpty) pool = fitting;
    final best = pool.map((i) => score(sayings[i])).reduce(max);
    final top = [
      for (final i in pool)
        if (score(sayings[i]) == best) i,
    ];
    final i = top[_random.nextInt(top.length)];
    _recent
      ..remove(i)
      ..add(i);
    while (_recent.length > remember) {
      _recent.removeAt(0);
    }
    return sayings[i];
  }
}
