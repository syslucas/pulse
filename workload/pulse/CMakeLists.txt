
set(DB_SOURCES pulse_db.cc)

add_library(pulse_db STATIC ${DB_SOURCES})

set_target_properties(pulse_db PROPERTIES LINKER_LANGUAGE CXX)
