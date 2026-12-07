Feature: Unloaders take the harvest to the silo and take turns at the choppers
  Three choppers harvest a 600 m by 200 m field as in field_three_choppers.feature. A road runs around the
  field 5 m from its edge with one lane in each direction (right-hand traffic, like an AutoDrive network), and
  from it a two-lane road leads to a silo. Between the field edge and the road is a 5 m strip.
  Numbers decided by the user (2026-12-06): an unloader holds 60 m^3 and is full after about 2.4 minutes at the pipe
  (600 m of harvesting at 15 km/h). It drives to the silo on the road at up to 50 km/h, unloads there in 30
  seconds and comes back.
  All unloaders form one pool: whichever is needed next goes to whichever chopper needs one next.
  Simulated with the same mod code as in the game; only physics, the field, the road and the silo are simulated.
  The result to look at is the animation of the whole field (results/logistik.html) with 4 unloaders per chopper;
  the scenarios check the rules. Estimate for 2000 m: an unloader's round is about 6.3 to 7.3 minutes (8 with
  starting, curves and turning), a load lasts 2.4 minutes, so 3 per chopper at least and 4 with a buffer.

  Background:
    Given a field of 600 m by 200 m with a road around it 5 m from the edge
    And 3 choppers harvest it in lands
    And an unloader is full after 600 m of harvesting
    And unloading at the silo takes 30 seconds
    And a silo 2000 m away
    And 12 unloaders, 4 per chopper

  # Driving to the silo and back ------------------------------------------------------------------------------

  @pending
  Scenario: Only a full unloader leaves its chopper
    When the field has been harvested
    Then every unloader left its chopper only when it was full or the chopper had finished

  @pending
  Scenario: Off the field only on the road
    When the field has been harvested
    Then off the field the unloaders drove only on the road and across the strip between field and road
    And on the road they kept to the right-hand lane, except to cross it

  # The way to the silo is chosen over the whole road, in both directions, not from the nearest road point.
  Scenario: The fastest way to the silo, in either direction
    Given a full unloader on the far side of the field from the silo road
    When it plans its way to the silo
    Then it compares entering the road in both directions, also across the near lane
    And it takes the way with the shortest driving time
    And its way across the field to the road only crosses harvested ground

  Scenario: The fastest way back to the chopper, in either direction
    Given an empty unloader at the silo
    When it is called to a chopper on the far side of the field
    Then it takes the way with the shortest driving time to the chopper
    And it leaves the road where its way to the chopper is shortest

  Scenario: Choosing the way costs no frame time
    Then the distances from every road point to the silo and back are computed once
    And choosing the way of one unloader takes less than 1 millisecond

  # Turning round (decided by the user) ----------------------------------------------------------------------------
  # Unloaders use the road in both directions. One whose way goes the other way turns round: in the strip, on
  # harvested ground, at a junction or with a 3-point turn where there is room. Never a round of the field only to
  # change direction, never against the direction of a lane.
  # Measured before: at the start an unloader drove round the whole field (twice on the bigger field) instead of
  # turning round; 158 to 164 s against the lane direction in an hour.

  Scenario: On the road, an unloader whose chopper is behind it turns round
    Given the whole field has been harvested
    And unloader A drives north from -10.25, 100 to a place at 20, 80 on the field
    When they have driven for 60 seconds
    Then A has reached its place
    And A drove at most 60 m along the road
    And A never drove against the direction of a lane

  Scenario: A full unloader facing away from the silo turns round instead of driving round the field
    Given the whole field has been harvested
    And a full unloader A leaves for the silo from -10.25, 30 facing north
    When they have driven for 90 seconds
    Then A is on the road to the silo
    And A never got more than 40 m further north than where it started
    And A never drove against the direction of a lane

  Scenario: Back from the silo to a chopper facing the other way it turns round instead of driving round the field
    Given only the outermost headland ring along the bottom has been harvested
    And an empty unloader A at the silo goes to a place at 250, 3.75 facing west
    When they have driven for 150 seconds
    Then A has reached its place
    And A never drove round the field
    And A never drove against the direction of a lane

  Scenario: An unloader in the strip facing the wrong way turns round in the strip or on the field
    Given the whole field has been harvested
    And unloader A drives north from -2.5, 100 to a place at -2.5, 60 in the strip
    When they have driven for 60 seconds
    Then A has reached its place
    And A drove at most 60 m along the road
    And A never drove against the direction of a lane

  # Measured on 600 m x 300 m with 3 choppers: unloaders drove up to 350 degrees round the field on the road, once
  # to a place 25 m away. A way more than half round the field is the last choice: first turning round, then the
  # next place behind the chopper.
  @pending
  Scenario: In the whole run no unloader drives more than half way round the field
    When the field has been harvested
    Then on the road round the field no unloader drove more than 180 degrees round it in one go

  Scenario: Getting onto the road it keeps 15 m from the vehicles on the lane
    Given the whole field has been harvested
    And a car drives east on the near lane below the field from 95, -6.75 at 40 km/h
    And a full unloader A leaves for the silo from 150, 20 facing south
    When they have driven for 40 seconds
    Then on the road A never came closer than 15 m to a vehicle on its lane
    And A never stood still on the road for longer than 2 seconds

  # Decided by the user (2026-12-07): beside the road is a 4 m grass shoulder, outside the ring road and on both
  # sides of the road to the silo (inside the ring the 5 m strip). Unloaders need room to manoeuvre and to reverse
  # with their trailers: one may stand there briefly, then go on on the road. A shoulder is not road.
  Scenario: Standing briefly on the grass beside the road is not standing on the road
    Given the whole field has been harvested
    And unloader A stands on the grass beside the road at 300, -13 facing east
    And unloader B stands on the grass beside the road at 154.5, -100 facing south
    When they have driven for 10 seconds
    Then A still stands on the grass beside the road
    And B still stands on the grass beside the road
    And A never stood still on the road for longer than 2 seconds
    And B never stood still on the road for longer than 2 seconds

  # Traffic on the road ---------------------------------------------------------------------------------------

  @pending
  Scenario: No traffic jam: unloaders pass each other on the road
    When the field has been harvested
    Then oncoming unloaders passed each other on their own lanes
    And unloaders on the same lane kept at least 15 m between them
    And no unloader stood still on the road

  # Traffic on the field ----------------------------------------------------------------------------------------
  # Agreed distances: unloader to unloader at least 5 m (passing or overtaking at 5 m is fine, driving at each
  # other is not); to another team's working chopper at least 13 m; to a standing chopper at least 1 m between
  # the outlines; through standing crop at most 2 seconds.
  # Measured before (900 m x 300 m, 4 choppers, 16 unloaders): unloaders stopped for every vehicle in front of them,
  # also for standing ones and face to face, so nobody ever moved again; the choppers stood for 3440 of 3600 s.
  # Scenarios tagged @proposal are proposals that still need the user's confirmation.

  Scenario: An unloader drives past a waiting unloader beside its way
    Given the whole field has been harvested
    And unloader B waits on the headland at 300, 30 facing east
    And unloader A drives east from 250, 24 to a place at 420, 24
    When they have driven for 40 seconds
    Then A never stood still because of another vehicle
    And the two unloaders never came closer than 5 m to each other
    And A has reached its place

  # A passage only one unloader wide (the cross lane, a cut between standing crop) is like a single-lane bridge
  # (decided by the user): in it everybody drives the same way; one coming the other way waits before it until it
  # is free. Of two that want in at the same time, the one with the higher priority goes first.
  # Measured (600 m x 300 m, 4 choppers): a full unloader and an empty one met head-on in the cross lane; the empty
  # one backed off and found no way any more, its chopper stood for 39 minutes.
  Scenario: Two unloaders never meet head-on in a lane only one unloader wide
    Given the field has been harvested only on a headland 30 m wide and in a lane 7.5 m wide from 300, 30 to 300, 170
    And unloader A drives north from 300, 8 to a place at 330, 185 on the headland
    And unloader B drives south from 300, 192 to a place at 270, 15 on the headland
    When they have driven for 150 seconds
    Then there was never more than one unloader in the lane
    And A has reached its place
    And B has reached its place

  # A cut only one unloader wide that ends at the chopper (decided by the user, 2026-12-06): the full unloader in it
  # cannot turn round there, it backs out of the cut; the next one waits before the cut until it is out.
  # Measured (300 m x 150 m, 2 choppers x 3 unloaders, v38): the full unloader stood in the cut between the chopper
  # and the next one, neither could move, the chopper stood for 45 minutes.
  Scenario: The full unloader backs out of a cut that ends at the chopper, the next one waits before it
    Given the field has been harvested only on a headland 30 m wide and in a lane 7.5 m wide from 150, 30 to 150, 110
    And a chopper harvests at the end of the lane at 150, 117 facing north
    And a full unloader A leaves for the silo from 150, 95 facing north
    And unloader B drives west from 300, 15 to a place at 150, 80 facing north
    When they have driven for 150 seconds
    Then A backed out of the lane
    And there was never more than one unloader in the lane
    And the two unloaders never came closer than 5 m to each other
    And A is on the road to the silo
    And B has reached its place

  # Two that meet face to face, 12 m apart, both on their way
  @proposal
  Scenario: A full unloader leaving for the silo has priority, the other one gives way
    Given the whole field has been harvested
    And a full unloader A leaves for the silo from 150, 42 facing south
    And unloader B drives north from 150, 30 to a place at 150, 194 on the headland
    When they have driven for 60 seconds
    Then A never stood still because of another vehicle
    And A did not give way
    And A is on the road to the silo
    And the two unloaders never came closer than 5 m to each other
    And no unloader stood still because of another one for longer than 4 seconds at a time
    And B has reached its place

  # Both stand, each in the other's way (as measured: nobody ever moved again)
  @proposal
  Scenario: In a standoff the full unloader has priority, the other one gives way
    Given the whole field has been harvested
    And a full unloader A leaves for the silo from 150, 42 facing south
    And unloader B stands 12 m ahead on A's way, facing A, on its way to a place at 150, 194 on the headland
    When they have driven for 60 seconds
    Then B gave way to A: it planned its way round A or backed off a little
    And A did not give way
    And A is on the road to the silo
    And the two unloaders never came closer than 5 m to each other
    And B has reached its place

  @proposal
  Scenario: No unloader stands still for a standing chopper for longer than a few seconds
    Given the whole field has been harvested
    And a chopper stands on the outer headland lane at 334, 196.25 facing east
    And a full unloader A leaves for the silo from 324, 196.25 facing east, 10 m behind the chopper
    When they have driven for 70 seconds
    Then no unloader stood still because of another one for longer than 4 seconds at a time
    And A is on the road to the silo
    And A kept at least 1 m between its outline and the chopper's

  @proposal
  Scenario: Queuing behind a moving unloader is fine
    Given the whole field has been harvested
    And unloader A drives east from 250, 24 to a place at 450, 24
    And unloader B drives east from 238, 24 to a place at 470, 24
    When they have driven for 40 seconds
    Then B did not plan its way round A
    And the two unloaders never came closer than 5 m to each other

  # Found in LogisticsSim (900 m x 300 m) and fixed; the rules are checked by unit tests
  # (tests/test_unloader_driver.lua, test_harvest_team.lua, test_unloader_navigator.lua), the scenarios are pending
  @pending @proposal
  Scenario: At a standing chopper its unloader makes room for one that cannot get past it
    Given the inner chopper waits for the outer one on the headland, its unloader beside it on the outer chopper's track
    And the outer chopper's next unloader stands behind that unloader
    Then the inner chopper's unloader backs up onto its own chopper's track, 25 m behind the chopper
    And the other one passes it
    And afterwards it goes back to the pipe before its chopper drives on

  @pending
  Scenario: After its turn at a corner the chopper's next unloader waits straight behind it
    Given the chopper has turned at a corner with a 3-point turn and waits for its next unloader
    Then the next unloader's place is straight behind the chopper, on harvested ground or in the strip

  @pending
  Scenario: Without a way to its chopper the unloader waits at a waiting spot, not on the road
    Given an unloader called to a chopper that is still enclosed by standing crop
    Then it drives to a waiting spot and tries again from there

  @pending
  Scenario: A full unloader in a cut it cannot turn round in leaves forward
    Given a full unloader in the first row of a pair, facing the chopper
    Then it follows its chopper's track until it has a way out
    And its way out leaves the cut forward

  @pending @slow
  Scenario: No deadlock with 4 choppers and 16 unloaders on a field of 900 m by 300 m
    Given a field of 900 m by 300 m with 4 choppers and 16 unloaders instead
    When the simulation has run for 60 minutes
    Then no unloader stood still on the field because of another one for longer than a few seconds, except behind a moving one
    And no chopper waited for an unloader that could not get to it

  # The car park (decided by the user) --------------------------------------------------------------------------
  # Every unloader that is not called (idle, or reserved for a chopper further ahead) waits in its own bay of a car
  # park, so they do not stand about anywhere and get in each other's way: bays side by side at 45 degrees like
  # lorries on a big car park, driven into forwards and left forwards. At first beside the ring road at the junction
  # of the road to the silo; once the headland along the long side nearest the junction is harvested where the bays
  # are, on that headland, away from the corners (the headland turns are there). An unloader keeps its bay until it
  # is called away: one parked at the junction stays there.

  Scenario: Before the headland is harvested, unloaders park at the junction of the road to the silo
    Given nothing has been harvested yet
    And a car park beside the ring road at the junction of the road to the silo
    And the chopper that calls next works at 300, 26 facing east
    When 3 unloaders are sent to wait
    Then every one stands in its own bay of the car park at the junction
    And the bays are side by side at 45 degrees to the road, driven into forwards from the road

  Scenario: Once the headland near the junction is harvested, unloaders park on it
    Given the headland has been harvested all round
    And a car park beside the ring road at the junction of the road to the silo
    And the chopper that calls next works at 300, 26 facing east
    When 3 unloaders are sent to wait
    Then every one stands in its own bay on the headland of the long side nearest the junction
    And every bay of the car park on the field is at least 10 m beyond the headland at the corners
    And every bay of the car park on the field lies on harvested ground

  Scenario: An unloader parked at the junction stays there until it is called
    Given nothing has been harvested yet
    And a car park beside the ring road at the junction of the road to the silo
    And the chopper that calls next works at 300, 26 facing east
    When 1 unloader is sent to wait
    And meanwhile the headland has been harvested all round
    And A1 is sent to wait again
    Then A1 still stands in its bay at the junction
    When A1 is called away
    And A1 is sent to wait again
    Then A1 stands in a bay on the headland

  @pending
  Scenario: In the whole run every unloader that is not called waits in its bay
    When the field has been harvested
    Then every unloader that was not called waited only in its own bay

  # Waiting spots: only if there is no car park or no free bay -------------------------------------------------
  # Decided by the user: once the headland has been harvested the first time, the waiting unloaders stand on the
  # headland, arranged so that they do not block each other. Before that they may wait in the strip.

  Scenario: Before the headland has been harvested, unloaders wait in the strip
    Given nothing has been harvested yet
    And the chopper that calls next works at 300, 26 facing east
    When 3 unloaders are sent to wait
    Then every one waits in the middle of the strip between field and road, parallel to the edge
    And the waiting unloaders are at least 20 m apart

  Scenario: Once the headland has been harvested, unloaders wait on it
    Given the headland has been harvested all round
    And the chopper that calls next works at 300, 26 facing east
    When 3 unloaders are sent to wait
    Then every one waits on the harvested headland, parallel to the edge
    And the headland beside every one of them is harvested over its whole width

  @proposal
  Scenario: Waiting unloaders on the headland keep a lane free and do not block each other
    Given the headland has been harvested all round
    And the chopper that calls next works at 300, 26 facing east
    When 3 unloaders are sent to wait
    Then the waiting unloaders are at least 20 m apart
    And between them and the road a lane of at least 9 m stays free: the strip and the outer part of the headland
    And none of them waits in a corner of the headland, where the headland turns are
    And none of them waits closer than 13 m to a working chopper

  Scenario: On a headland harvested only in part, unloaders wait where it is harvested
    Given the headland has been harvested only along the bottom edge from 200 to 400 m
    And the chopper that calls next works at 100, 26 facing east
    When 1 unloader is sent to wait
    Then every one waits on the harvested headland, parallel to the edge
    And the headland beside every one of them is harvested over its whole width

  @pending
  Scenario: Unloaders that are not needed wait beside the field, not on the road and not on the crop
    When the field has been harvested
    Then every waiting unloader stood in the strip between field and road or on the harvested headland
    And waiting unloaders were never closer than 5 m to each other

  @pending
  Scenario: The waiting unloader is close to the chopper that needs it next
    When the field has been harvested
    Then a called unloader needed on average less than 60 seconds to reach its chopper

  # Choosing the next unloader (decided by the user) -----------------------------------------------------------
  # Not every unloader against every chopper in every frame: that costs too much frame time, in the game as well.
  # "Don't find the best, find one that is not bad."

  Scenario: Only unloaders that are ready are considered
    Given a chopper whose unloader at the pipe is 30 percent full
    And one unloader full on its way to the silo, one on the road back that is not ready yet and two empty ones waiting beside the field
    When the dispatcher has run for 10 seconds
    Then the time to the chopper was only estimated for the two waiting ones

  Scenario: The first unloader that arrives in time is taken, not the best one
    Given a chopper whose unloader at the pipe reaches its reserve in 20 seconds
    And waiting unloaders in this order of the straight line to the chopper, needing 8, 2 seconds
    When the dispatcher chooses the next unloader
    Then it takes the one needing 8 seconds
    And it did not estimate the time of the one needing 2 seconds

  Scenario: Without one that arrives in time, the 37 percent rule
    Given a chopper without any unloader
    And waiting unloaders in this order of the straight line to the chopper, needing 50, 30, 40, 20, 60 seconds
    When the dispatcher chooses the next unloader
    Then it takes the one needing 20 seconds
    And it did not estimate the time of the one needing 60 seconds

  Scenario: The choice is kept, and only a few estimates per frame
    Given a chopper whose unloader at the pipe is 10 percent full
    And waiting unloaders in this order of the straight line to the chopper, needing 25, 24, 23, 22, 21, 20 seconds
    When the dispatcher has run for 10 seconds
    Then it estimated at most 2 times per frame
    And after its choice it estimated only the chosen one again, at most every 5 seconds

  Scenario: An unloader only learns about the vehicles near it
    Given unloaders at 0, 0 and 29, 0 and 31, 0 and a chopper at 500, 500
    Then the traffic of the unloader at 0, 0 only contains the one at 29, 0

  Scenario: The mod's work per frame stays small
    Given 4 choppers and 16 unloaders on a field of 900 m by 300 m
    When the simulation has run for 600 seconds
    Then the mod's update took less than 1 ms per frame on average

  # Taking turns ---------------------------------------------------------------------------------------------

  # Decided by the user: how long the one at the pipe lasts at the measured rate, how long the next one needs to get
  # there and settle in (10 s), with a 20 % buffer on that; and if two will not do, the chopper gets a third (up to
  # three called besides the one at the pipe). The next one comes behind the chopper, the ones after it wait on
  # harvested ground near it. Chopper 100 l/s, unloaders of 40000 l: a full load lasts 400 s.
  # A 80 % full lasts 80 s; B needs 1.2 * (60 s + 10 s) = 84 s: called. After B's whole load the next is needed in
  # 480 s; C needs 1.2 * (400 s + 10 s) = 492 s: called too. The next after C is needed in 880 s; D needs
  # 1.2 * (600 s + 10 s) = 732 s: not yet.
  Scenario: The next unloaders are called by how long the one at the pipe lasts and how long they need to get there
    Given a chopper harvesting 100 litres per second with unloader A of 40000 litres at its pipe, 80 percent full
    And empty unloaders B 60 seconds, C 400 seconds and D 600 seconds away
    When the dispatcher has decided
    Then B is called to the chopper
    And C is reserved for the chopper
    And D is not called

  # Decided by the user (measured: A15 called by H1 at 55:35 drove off the field, along the road and back on): rather
  # wait on harvested ground near the chopper until there is a short way. A way that leaves the field and is more
  # than twice the straight line is a detour; only the one needed at the pipe now takes it.
  @pending
  Scenario: The next unloader waits near its chopper instead of driving a long way round
    When the field has been harvested
    Then no unloader called as the next one drove off the field and back to a chopper less than half as far away

  # Not a straight line: the way the unloader will really drive (across the harvested field only, on the road in
  # either direction, into a cut only from the start of its row). A straight-line guess sends it too late.
  @pending
  Scenario: The time to the chopper is estimated along the real way
    Given an unloader waiting beside the field and a chopper in a cut through standing crop
    When the dispatcher estimates how long the unloader needs to get to the chopper
    Then the estimate is the driving time along the way it will take, within 20 percent
    And estimating costs no frame time worth mentioning (at most a few field floods per second for all choppers)

  @pending
  Scenario: The replacement is there before the unloader at the pipe is full
    When the field has been harvested
    Then the handover from the full unloader to the next one took the chopper no more than 2 m without an unloader at its pipe

  @pending
  Scenario: Every rule from the field without logistics still holds
    When the field has been harvested
    Then no unloader drove through standing crop for longer than 2 seconds
    And no two unloaders were ever closer than 5 m to each other on the field, except at the handover
    And the outer chopper always stayed in front on the headland

  # Fewer unloaders: the choppers wait, nothing else changes -----------------------------------------------------

  @pending
  Scenario Outline: With fewer unloaders the choppers wait, but there is still no jam
    Given <unloaders> unloaders instead
    When the field has been harvested
    Then no unloader stood still on the road
    And unloaders on the same lane kept at least 15 m between them
    And every waiting unloader stood in the strip between field and road or on the harvested headland
    And no unloader drove through standing crop for longer than 2 seconds

    Examples:
      | unloaders |
      | 6         |
      | 9         |

  # The handover in the double cut of a pair ---------------------------------------------------------------------
  # Lands are opened in pairs (field_three_choppers.feature): the first cut is two working widths (15 m) wide, but
  # only behind the second chopper; between the two choppers of the pair only the first chopper's row is cut.
  # Unloaders are 3 m wide in the simulation (in the game the mod reads the width of the vehicle).
  # While opening the pair both unloaders drive behind their choppers, each in its chopper's row.

  @pending
  Scenario: At the second chopper of the pair the next unloader passes in the other row
    Given the second chopper of a pair in the double cut and its unloader nearly full
    Then the next unloader comes up beside the full one in the other row of the double cut
    And it takes over at the pipe without the chopper stopping

  @pending
  Scenario: At the first chopper of the pair the two unloaders pass side by side in its row
    Given the first chopper of a pair in the double cut and its unloader will be full within the next 60 m
    Then the next unloader comes up the first chopper's row past the second chopper
    And the full one makes room: it moves over to the side of its row or backs a few metres into the double-wide part
    And the next one passes it; it is tight only on the short stretch between the two choppers
    And the two keep at least 0.5 m apart sideways
    And neither of them drives more than 0.5 m into the standing crop
  # Decided: in the cut the full unloader cannot turn round; it follows to the end of the row, however far that is
  @pending
  Scenario: The full unloader follows to the end of the cut, then leaves
    Given a full unloader behind the active one in the double cut
    Then it follows behind the active one at least the agreed distance back
    And at the end of the row it leaves over the headland to the road
    And it never drives on standing crop
  # Later, if following to the end of the row is not good enough: out of the cut through a loop the chopper cuts
  # into standing crop it has to harvest anyway. This happens only once per land, in its first row.
  @pending @later
  Scenario: The full unloader leaves the cut through a loop
    Given a full unloader behind the next one in a cut through standing crop
    Then the chopper has cut a loop beside the cut before, preferably into its own land
    And into the neighbouring land only where its own land leaves no room for the loop
    And the full unloader drives round the loop until it faces back down the cut
    And it drives down the harvested cut to the headland and on to the road
    And it never drives on standing crop

  # The cross lane (decided, kept for later; first the logistics without it, then both are measured) -------------
  # Rows of 600 or 900 m: an unloader is full after 400 m and may have to follow its chopper up to 500 m to the end
  # of the row. With more than 2 choppers one of them first cuts a lane across the rows, in the middle of the field
  # or where the field's length says; the others drive their rows straight through it, without turning, and a full
  # unloader leaves its row there. With more choppers (5) there may be two cross lanes; the inner choppers turn off
  # the headland into the field to cut them.
  @pending @later
  Scenario: With more than 2 choppers a cross lane is cut across the rows
    Given 3 or more choppers on the field
    Then one chopper cuts a lane across the rows before the rows next to it are harvested
    And the choppers drive their rows straight through the cross lane without turning
    And a full unloader leaves its row at the cross lane or the headland, whichever it reaches first

  @pending @later
  Scenario: The field with a cross lane is measured against the field without
    When a field of 900 m by 300 m has been harvested by 3 and by 4 choppers, each with and without a cross lane
    Then the report shows for every chopper its time and the area it harvested
    And how far full unloaders followed their choppers before they could leave
    And how long the choppers waited for an unloader

  # Other traffic: vehicles the mod does not drive -----------------------------------------------------------------
  # Open: how much room, and who gives way. To be agreed.
  @pending @later
  Scenario: Choppers and unloaders look out for vehicles they don't drive
    Given other vehicles on the road and on the field that the mod does not drive
    When the field has been harvested
    Then no chopper and no unloader touched one of them
    And no unloader stood still on the road because of one of them for longer than it needed to let it pass
