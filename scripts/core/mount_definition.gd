class_name MountDefinition
extends Resource

@export var id := "courser"
@export var display_name := "Alder Courser"
@export var visual_scene: PackedScene
@export var walk_speed := 2.2
@export var trot_speed := 5.8
@export var gallop_speed := 12.5
@export var max_stamina := 100.0
@export var walk_stride_m := 1.75
@export var trot_stride_m := 2.75
@export var gallop_stride_m := 5.8
@export var body_collision_size := Vector3(0.88, 1.38, 2.30)
@export var body_collision_offset := Vector3(0.0, 0.72, 0.0)
@export var neck_collision_radius := 0.24
@export var neck_collision_height := 0.92
@export var neck_collision_offset := Vector3(0.0, 1.13, -0.72)
@export var neck_collision_rotation_degrees := -52.0
@export var interaction_size := Vector3(1.34, 1.88, 2.82)
@export var interaction_offset := Vector3(0.0, 0.92, 0.0)
@export var navigation_radius := 0.68
@export var navigation_height := 1.78
@export var rider_seat_marker := &"RiderSeat"
@export var saddle_seat_contact_marker := &"SaddleSeatContact"
@export var saddle_thigh_left_marker := &"SaddleThighSurface_L"
@export var saddle_thigh_right_marker := &"SaddleThighSurface_R"
@export var rein_hand_left_marker := &"ReinHand_L"
@export var rein_hand_right_marker := &"ReinHand_R"
@export var stirrup_foot_left_marker := &"StirrupFoot_L"
@export var stirrup_foot_right_marker := &"StirrupFoot_R"
@export var rider_grip_left_marker := &"RiderGrip_L"
@export var rider_grip_right_marker := &"RiderGrip_R"
@export var rider_sole_left_marker := &"RiderSole_L"
@export var rider_sole_right_marker := &"RiderSole_R"
@export var rider_pelvis_seat_marker := &"RiderPelvisSeat"
@export var rider_inner_thigh_left_marker := &"RiderInnerThigh_L"
@export var rider_inner_thigh_right_marker := &"RiderInnerThigh_R"
@export var metadata_marker := &"HorseMetadata"
@export var dismount_left_marker := &"Dismount_L"
@export var dismount_right_marker := &"Dismount_R"
@export var dismount_rear_marker := &"Dismount_Rear"
@export var rider_seat_fallback := Vector3(0.0, 0.78, -0.42)

# These are acceptance limits, not tuning ranges. HorseMetadata must publish the
# same values before a mount can be entered; runtime never silently widens them.
@export var max_rein_grip_error_m := 0.12
@export var max_stirrup_sole_error_m := 0.10
@export var max_pelvis_seat_error_m := 0.05
@export var min_thigh_saddle_clearance_m := 0.025
@export var max_thigh_saddle_clearance_m := 0.16
