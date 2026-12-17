# Author: Tyler Huang

# Date: 9/21/2026 

# Description:
# This file contains functions for defining and executing QC for skim outputs based on file/skim type for the freight model.
# ALL execution will be done in run_freight_QC.r, which will call the functions defined in this file.

# This file is organized by the following sections:
# 1. QC Functions: Functions that define the QC for each skim output type. 
# Each function will take in the current and new skim output file data, as well as any additional arguments needed for the QC, and return a data frame containing the QC results.
# 2. File handling and QC routing functions: Functions that handle file pair matching, filename/year/scenario parsing, QC function identification,
# argument generation based on identified QC function, and QC function assembly.
# 3. Execution function: A function that executes the QC for all skim output files through iteration over the 
# current and new directories, using the architecture defined in the file handling and QC routing functions.

# run_freight_QC.r
# |
# +-- Load required R packages
# +-- Set input, output, and report paths
# +-- Source freight_QC_functions.r
# +-- Read crosswalk sheets
# +-- Clear existing output files
# +-- Set QC options (EMPLOYMENT_UPDATE, ZONE_UPDATE, skLim, selection)
# |
# +-- Call execution(...)
#     |
#     +-- List files in currentDir and newDir
#     +-- Match files by relative path
#     +-- Write unmatched file paths to qc_unmatched.txt
#     +-- Keep only file types included in selection
#     |
#     +-- For each matched file pair
#     |   |
#     |   +-- Parse filename and relative path
#     |   |   +-- Extract filename
#     |   |   +-- Extract year, if present
#     |   |   +-- Extract scenario folder, if present
#     |   |
#     |   +-- Route filename to a QC type using route_file()
#     |   +-- Look up QC function and output definitions in qc_registry
#     |   +-- Read current and new CSV files
#     |   +-- Pass only the arguments required by that QC function
#     |   +-- Run the QC function
#     |   +-- Log processing/errors to qc_CompareReport.txt
#     |   +-- Add returned result(s) to the appropriate output sheet(s)
#     |
#     +-- Concatenate results for each sheet
#     +-- Sort sheets that define arrange_by columns, if defined
#     +-- Return QC results
# |
# +-- Write returned results to the sorted and dated Excel files

# Input Files (via run_freight_QC.r): 
# 2 file directories containing the current and new skim output files.
# MFN_crosswalks.xlsx: crosswalk  document for POE, mode path, ports, and zones.

# Output Files (via run_freight_QC.r):
# Update this section: 
# qc_CompareReport.txt: Text file containing the QC report for all skim output files.
# qc_unmatched.txt: Text file containing the list of unmatched files between the current and new skim output directories.

# Adding New QC Functions:
# 1. To add a new QC function (for a new file type), define the function in this file, following the structure of the existing QC functions. Each QC function should 
# take in the current and new skim output file data, as well as any additional arguments needed for the QC, and return a data frame containing the QC results.
# 
# 2. In addition, edit the route_file() function to include the new QC function in the routing logic, based on the file name pattern.
# For example, if the new QC function is for a file type with a name pattern of "data_modepath_skims" in the directories and a QC function named "mode_path_skims", 
# the following line should be added to the route_file() function:
#     str_detect(file_name, "^data_truck_EE") ~ "truck_ee",
# NOTE: the key after ~ MUST match the name of the QC list in the qc_registry list. e.g. "truck_ee" corresponds to the qc_registry list name as shown in step 3.
# 
# If the new file type is a static file that does not require QC, the following line should be added instead:
#     str_detect(file_name, "^new_static_file") ~ "staticFile",
# 
# 3. Lastly, to work properly with the routing and execution pipeline for automated QC for the two directories, the new QC function 
# should be added to the qc_registry list.
# This qc_registry is a list of lists whose purpose is to create a centralized organized structure for executing the QC pipeline.

# NOTE: If the new file type is a static file, no new QC function or qc_registry entry is needed, 
# but the new file type should be added to the route_file() function to be routed to "staticFile" for static file QC.
 
#-- QC FUNCTIONS
### CHANGE FILES #####
truck_ee <- function(inCurrent, inNew, year = NA_real_, scen = NA_character_, 
                     EMPLOYMENT_UPDATE = NA_character_, skLim = NA_real_, in_POE){
  #' This function: checks if all POE ID’s are in expected range, if not stops code; 
  #' Also compares current vs new: merge on ‘production_zone’ and ‘consumption_zone’; using crosswalk, flags direction of POE; 
  #' if POE directions from region are equal then data okay; filters to keep only differences; exports as supplemental data tab.
  #' 
  #' Args:
  #'  inCurrent (data.frame): The data frame containing the current directory's file.
  #'  inNew (data.frame): The data frame containing the new directory's file.
  #'  year (numeric): The year associated with the skim output data. (as an optional argument depending on file type;NA_real_ if not applicable)
  #'  scen (character): The scenario associated with the skim output data. (as an optional argument depending on file type; NA_character_ if not applicable)
  #'  EMPLOYMENT_UPDATE (character): A flag indicating whether employment updates are expected ("yes") or not ("no"). (as an optional argument depending on file type; NA_character_ if not applicable)
  #'  ZONE_UPDATE (character): A flag indicating whether zone updates are expected ("yes") or not ("no"). (as an optional argument depending on file type; NA_character_ if not applicable)
  #'  skLim (numeric): The threshold for percent difference in mesozone skims to trigger a printout. (as an optional argument depending on file type; NA_real_ if not applicable)
  #'  in_POE (data.frame): The data frame containing the crosswalk information.
  #' 
  #' Returns:
  #'  qcOut (data.frame): The data frame containing the QC output.

  inCurrent <- inCurrent %>% rename(C_poe = poe, C_poe2 = poe2)    #Load Current file and amend column names
  inNew <- inNew %>% rename(N_poe = poe, N_poe2 = poe2)      #Load New file and amend column names

  # Check POE IDs are in expected range; if not stop code
    valid_poes <- in_POE$POE
    input_poe <- list(
      current_poe = inCurrent$poe,
      current_poe2 = inCurrent$poe2,
      new_poe = inNew$poe,
      new_poe2 = inNew$poe2
    )|> unlist() |> unique()
    
    poe_check <- all(input_poe %in% valid_poes)
    invalid_poes <- setdiff(input_poe, valid_poes)

    if (poe_check == FALSE) {
      stop("POE IDs not found in crosswalk: ", paste(invalid_poes, collapse = ", "))
    }

  qcOut <- full_join(inCurrent, inNew, by = join_by(Production_zone, Consumption_zone)) %>%                #Join data
        left_join(in_POE, by = c("C_poe2" = "POE")) %>%                                                      #Bind crosswalk
        rename(CState2 = State, CDirection2 = Direction) %>%
        left_join(in_POE, by = c("C_poe" = "POE")) %>%
        rename(CState = State, CDirection = Direction) %>%
        left_join(in_POE, by = c("N_poe2" = "POE")) %>%
        rename(NState2 = State, NDirection2 = Direction) %>%
        left_join(in_POE, by = c("N_poe" = "POE")) %>%
        rename(NState = State, NDirection = Direction) %>%
        filter((NDirection != CDirection) | (NDirection2 != CDirection2)) %>%
        select(
          Production_zone, Consumption_zone,
          C_poe2, C_poe, N_poe2, N_poe,
          CState, NState, CDirection, NDirection,
          CState2, NState2, CDirection2, NDirection2
        )   

  return(qcOut)
}

truck_ie <- function(inCurrent, inNew, year = NA_real_, scen = NA_character_, 
                     EMPLOYMENT_UPDATE = NA_character_, ZONE_UPDATE = NA_character_, skLim = NA_real_, in_POE){
  #' This function: checks all POE ID’s are in expected range, if not stop code; 
  #' Also compares current vs new: merges on ‘production_zone’ and ‘consumption_zone’; filters to keep only differences; if difference is from switching to 
  #' a nearby node (same state or same flagged direction in crosswalk), then filter out as this is no issue; exports as supplemental data tab. 
  #' 
  #' Args:
  #'  inCurrent (data.frame): The data frame containing the current directory's file.
  #'  inNew (data.frame): The data frame containing the new directory's file.
  #'  year (numeric): The year associated with the skim output data. (as an optional argument depending on file type;NA_real_ if not applicable)
  #'  scen (character): The scenario associated with the skim output data. (as an optional argument depending on file type; NA_character_ if not applicable)
  #'  EMPLOYMENT_UPDATE (character): A flag indicating whether employment updates are expected ("yes") or not ("no"). (as an optional argument depending on file type; NA_character_ if not applicable)
  #'  ZONE_UPDATE (character): A flag indicating whether zone updates are expected ("yes") or not ("no"). (as an optional argument depending on file type; NA_character_ if not applicable)
  #'  skLim (numeric): The threshold for percent difference in mesozone skims to trigger a printout. (as an optional argument depending on file type; NA_real_ if not applicable)
  #'  in_POE (data.frame): The data frame containing the crosswalk information.
  #' 
  #' Returns:
  #'  qcOut (data.frame): The data frame containing the QC output.
   
  # Amend column names
  inCurrent <- inCurrent %>% rename(C_poe = poe)
  inNew     <- inNew %>% rename(N_poe = poe)

  valid_poes <- in_POE$POE
  input_poe <- list(
      current_poe = inCurrent$poe,
      new_poe = inNew$poe
    )|> unlist() |> unique()
    
  poe_check <- all(input_poe %in% valid_poes)
  invalid_poes <- setdiff(input_poe, valid_poes)

  if (poe_check == FALSE) {
    stop("POE IDs not found in crosswalk: ", paste(invalid_poes, collapse = ", "))
  }

  qcOut <- full_join(inCurrent, inNew, by = join_by(Production_zone, Consumption_zone)) %>%
    left_join(in_POE, by = c("C_poe" = "POE")) %>%
    rename(CState = State, CDirection = Direction) %>%
    left_join(in_POE, by = c("N_poe" = "POE")) %>%
    rename(NState = State, NDirection = Direction) %>%
    filter(N_poe != C_poe| 
      NDirection != CDirection |
      NState != CState) %>%
    mutate(Year = year, Scenario = scen) %>%
    select(
      Scenario, Year, Production_zone, Consumption_zone,
      C_poe, N_poe, CState, NState, CDirection, NDirection
    )

  return(qcOut)
}

zone_employment <- function(inCurrent, inNew, year = NA_real_, scen = NA_character_, 
                            EMPLOYMENT_UPDATE = NA_character_, ZONE_UPDATE = NA_character_, skLim = NA_real_, report, in_zones, rel_path){
  #' This function: sets ‘EMPLOYMENT_UPDATE’ flag at beginning of script; Compares current vs new ‘totalEmp’; filters to keep any differences > skLim (used to be any differences i.e. 0); 
  #' if EMPLOYMENT_UPDATE flag == ‘no’ but there are differences detected, stops code; otherwise, exports as supplemental data tab.
  #' 
  #' Args:
  #'  inCurrent (data.frame): The data frame containing the current directory's file.
  #'  inNew (data.frame): The data frame containing the new directory's file.
  #'  year (numeric): The year associated with the skim output data. (as an optional argument depending on file type;NA_real_ if not applicable)
  #'  scen (character): The scenario associated with the skim output data. (as an optional argument depending on file type; NA_character_ if not applicable)
  #'  EMPLOYMENT_UPDATE (character): A flag indicating whether employment updates are expected ("yes") or not ("no"). (as an optional argument depending on file type; NA_character_ if not applicable)
  #'  ZONE_UPDATE (character): A flag indicating whether zone updates are expected ("yes") or not ("no"). (as an optional argument depending on file type; NA_character_ if not applicable)
  #'  skLim (numeric): The threshold for percent difference in mesozone skims to trigger a printout. (as an optional argument depending on file type; NA_real_ if not applicable)
  #'  report (character): The path to the report file where any errors or messages will be logged.
  #' 
  #' Returns:
  #'  qcOut (data.frame): The data frame containing the QC output.

    equal_check <- all.equal(inCurrent, inNew)

    if (!isTRUE(equal_check) && EMPLOYMENT_UPDATE == "no") {
      stop("Unexpected change detected in ", rel_path, " and EMPLOYMENT_UPDATE is set to 'no'.")
    }
    else if(!isTRUE(equal_check) && EMPLOYMENT_UPDATE == "yes"){
        inCurrent <- inCurrent %>% rename(currentEmp = totalemp) %>% mutate(current_present = TRUE) #Amend Current file column names
        inNew <- inNew %>% rename(newEmp = totalemp) %>% mutate(new_present = TRUE)    #Amend New file column names

        join <- full_join(inCurrent, inNew, by = join_by(Zone, mesozone)) %>% #Merge new and current data
          mutate(
              currentEmp = if_else(is.na(current_present), 0, currentEmp),
              newEmp = if_else(is.na(new_present), 0, newEmp)
            )

        qcOut <- join %>% 
          left_join(in_zones, by = join_by(Zone == Zone17)) %>%                      #Bind ZONE crosswalk
          summarize(
            currentEmpSum = sum(currentEmp),
            newEmpSum = sum(newEmp),
            .by = County
          ) %>%
          mutate(Difference = newEmpSum - currentEmpSum,                           #Calculate employment difference
                 Percent = round(Difference/(currentEmpSum),3)) %>%          #Calculate employment percent difference, round 3 decimal places
          # filter(abs(Percent) > skLim)%>%                                     #Filter employment difference > skLim (used to be 0)
          mutate(Year = year) %>%                                                  #Assign year variable to different data
          select(Year, County, currentEmpSum, newEmpSum, Difference, Percent)     #Select template column names

        return(qcOut)
      }           
    else if(isTRUE(equal_check) && EMPLOYMENT_UPDATE == "yes"){
        message(paste0("No differences detected in ", rel_path, " and EMPLOYMENT_UPDATE is set to 'yes'."))
      }  
    else if(isTRUE(equal_check) && EMPLOYMENT_UPDATE == "no"){
        message(paste0("No differences detected in ", rel_path, " and EMPLOYMENT_UPDATE is set to 'no'."))
      }
       
}

zone_skims <- function(inCurrent, inNew, year = NA_real_, scen = NA_character_, 
                        EMPLOYMENT_UPDATE = NA_character_, ZONE_UPDATE = NA_character_, skLim = NA_real_, in_zones){
  #' This function: compares current vs new; filters to keep any differences > skLim (used to be 0 and 0.01); exports as supplemental data tab.
  #' 
  #' Args:
  #'  inCurrent (data.frame): The data frame containing the current directory's file.
  #'  inNew (data.frame): The data frame containing the new directory's file.
  #'  year (numeric): The year associated with the skim output data. (as an optional argument depending on file type;NA_real_ if not applicable)
  #'  scen (character): The scenario associated with the skim output data. (as an optional argument depending on file type; NA_character_ if not applicable)
  #'  EMPLOYMENT_UPDATE (character): A flag indicating whether employment updates are expected ("yes") or not ("no"). (as an optional argument depending on file type; NA_character_ if not applicable)
  #'  ZONE_UPDATE (character): A flag indicating whether zone updates are expected ("yes") or not ("no"). (as an optional argument depending on file type; NA_character_ if not applicable)
  #'  skLim (numeric): The threshold for percent difference in mesozone skims to trigger a printout. (as an optional argument depending on file type; NA_real_ if not applicable)
  #'  in_zones(data.frame): The data frame containing the crosswalk information.
  #' 
  #' Returns:
  #'  qcOut (data.frame): The data frame containing the QC output.
 
    od_qc <- function(od_county){ # function arguments will be either 'OCounty' or 'DCounty'
    #Amend Current and New file column names
        inCurrent <- inCurrent %>% 
          rename(C_Peak = Peak, C_OffPeak = OffPeak, C_Miles = Miles) %>% mutate(current_present = TRUE)
        
        inNew <- inNew %>%
          rename(N_Peak = Peak, N_OffPeak = OffPeak, N_Miles = Miles) %>% mutate(new_present = TRUE)
        
        #Merge data, calculate differences
        #Peak and OffPeak Times; ussume time difference of 1 minute is okay
        #Distance
        qcOut <- full_join(inCurrent, inNew, by = join_by(Origin, Destination)) %>%
          mutate(
                C_Peak    = if_else(is.na(current_present), 0, C_Peak),
                C_OffPeak = if_else(is.na(current_present), 0, C_OffPeak),
                C_Miles   = if_else(is.na(current_present), 0, C_Miles),
                N_Peak    = if_else(is.na(new_present), 0, N_Peak),
                N_OffPeak = if_else(is.na(new_present), 0, N_OffPeak),
                N_Miles   = if_else(is.na(new_present), 0, N_Miles)) %>%
          left_join(in_zones, by = join_by(Origin == Zone17)) %>%
          rename(OCounty = County) %>%
          left_join(in_zones, by = join_by(Destination == Zone17)) %>%
          rename(DCounty = County)%>%
          mutate(OCounty = ifelse(is.na(OCounty), "POE", OCounty),
                 DCounty = ifelse(is.na(DCounty), "POE", DCounty)) %>%
          summarize(CPeak = sum(C_Peak),
                    NPeak = sum(N_Peak),
                    COffPeak = sum(C_OffPeak),
                    NOffPeak = sum(N_OffPeak),
                    CMiles = sum(C_Miles),
                    NMiles= sum(N_Miles),
                    .by = all_of(od_county)) %>%
          mutate(Year = year,
                 diff_Peak = NPeak - CPeak,
                 perc_Peak = round(diff_Peak/CPeak,3),
                 diff_OffPeak = NOffPeak - COffPeak,
                 perc_OffPeak = round(diff_OffPeak/COffPeak, 3),
                 diff_Mi = NMiles - CMiles,
                 perc_Mi = round(diff_Mi/CMiles, 3),
                 flagPeaks = ifelse(abs(perc_Peak) > skLim | abs(perc_OffPeak) > skLim, 1, 0),
                 flagMi = ifelse(abs(perc_Mi) > skLim, 1, 0)) %>% 
          # filter(flagPeaks == 1 | flagMi == 1) %>%    #filter to keep only OD pairs with differences
          select(
            Year, all_of(od_county),
            CPeak, NPeak, diff_Peak, perc_Peak,
            COffPeak, NOffPeak, diff_OffPeak, perc_OffPeak,
            CMiles, NMiles, diff_Mi, perc_Mi, flagPeaks, flagMi
          )   # to hardcode columns we want 
        
    return(qcOut)
  }
  return(list(
    by_origin = od_qc("OCounty"),
    by_destination = od_qc("DCounty")
  ))
}

mesozone_skims <- function(inCurrent, inNew, year = NA_real_, scen = NA_character_, 
                            EMPLOYMENT_UPDATE = NA_character_, ZONE_UPDATE = NA_character_, skLim = NA_real_, in_mesozones){
  #' This function: compares current vs new; filters to keep any differences greater than skLim; exports as supplemental data tab. (Filter used to be |1%|, now set to skLim)
  #' 
  #' Args:
  #'  inCurrent (data.frame): The data frame containing the current directory's file.
  #'  inNew (data.frame): The data frame containing the new directory's file.
  #'  year (numeric): The year associated with the skim output data. (as an optional argument depending on file type;NA_real_ if not applicable)
  #'  scen (character): The scenario associated with the skim output data. (as an optional argument depending on file type; NA_character_ if not applicable)
  #'  EMPLOYMENT_UPDATE (character): A flag indicating whether employment updates are expected ("yes") or not ("no"). (as an optional argument depending on file type; NA_character_ if not applicable)
  #'  ZONE_UPDATE (character): A flag indicating whether zone updates are expected ("yes") or not ("no"). (as an optional argument depending on file type; NA_character_ if not applicable)
  #'  skLim (numeric): The threshold for percent difference in mesozone skims to trigger a printout. (as an optional argument depending on file type; NA_real_ if not applicable)
  #' 
  #' Returns:
  #'  qcOut (data.frame): The data frame containing the QC output.
   
  mz_qc <- function(od_county){ # function arguments will be either 'OCounty' or 'DCounty'
    inCurrent <- inCurrent %>% set_names(c("Origin", "Destination", "currentTime")) %>%
      mutate(current_present = TRUE) # added capitalization for origin and destination for consistency

    inNew <- inNew %>%
      set_names(c("Origin", "Destination", "newTime")) %>%
      mutate(new_present = TRUE)

    mesozones_added <- in_mesozones |> mutate(
    County = case_when(
      Mesozone >= 133 & Mesozone <= 299 ~ "National",
      Mesozone >= 300 ~ "International",
      TRUE ~ as.character(County)
      )
    )
    
    #Merge new and current data; calculate summary stats
    qcOut <- full_join(inCurrent, inNew, by = join_by(Origin, Destination)) %>%   #Merge current and new data
          mutate(currentTime = if_else(is.na(current_present), 0, currentTime),
               newTime = if_else(is.na(new_present), 0, newTime)) %>%
          left_join(mesozones_added, by = join_by(Origin == Mesozone)) %>%
          rename(OCounty = County, ORegion = Region) %>%
          left_join(mesozones_added, by = join_by(Destination == Mesozone)) %>%
          rename(DCounty = County, DRegion = Region)%>%
          summarize(
            currentTime = sum(currentTime), 
            newTime = sum(newTime), 
            .by = all_of(od_county)) %>%  #Sum all differences
          mutate(Year = year,                                                         #Flag current year of data
                 currentTime = currentTime,
                 newTime = newTime,
                 Difference = newTime - currentTime,                                  #Calculate difference in skim time
                 Percent = round(Difference/(currentTime),7)) %>%           #Calculate percent difference in skim time
          select(Year, all_of(od_county),
            currentTime, newTime, Difference, Percent)   #Select column names of target dataframe # added capitalization for origin and destination
          # filter(abs(Percent) >= skLim)%>%   #Filter to keep percent differences > |1%|
          # arrange(Origin, Destination, Year)                                                  
    return(qcOut)
    }

  return(list(
    by_origin = mz_qc("OCounty"),
    by_destination = mz_qc("DCounty")
  ))
}

mode_path_miles <- function(inCurrent, inNew, year = NA_real_, scen = NA_character_,
                            EMPLOYMENT_UPDATE = NA_character_, ZONE_UPDATE = NA_character_, skLim = NA_real_, in_modePath) {
  #' Args:
  #'  inCurrent (data.frame): The data frame containing the current directory's file.
  #'  inNew (data.frame): The data frame containing the new directory's file.
  #'  year (numeric): The year associated with the skim output data. (as an optional argument depending on file type;NA_real_ if not applicable)
  #'  scen (character): The scenario associated with the skim output data. (as an optional argument depending on file type; NA_character_ if not applicable)
  #'  EMPLOYMENT_UPDATE (character): A flag indicating whether employment updates are expected ("yes") or not ("no"). (as an optional argument depending on file type; NA_character_ if not applicable)
  #'  ZONE_UPDATE (character): A flag indicating whether zone updates are expected ("yes") or not ("no"). (as an optional argument depending on file type; NA_character_ if not applicable)
  #'  skLim (numeric): The threshold for percent difference in mesozone skims to trigger a printout. (as an optional argument depending on file type; NA_real_ if not applicable)
  #'  in_modePath (data.frame): The data frame containing the crosswalk information.
  #' 
  #' Returns:
  milescols_qc <- function(group) { # columns: 
    bind_rows(
      Current = inCurrent,
      New = inNew,
      .id = "Version"
    ) %>%
    mutate(RlTrnfr = ifelse(is.na(RlTrnfr), 1, 0)) %>% # not changing dwell stuff yet 
    left_join(in_modePath, by = c("MinPath" = "Path")) %>%
    pivot_longer(
        cols = all_of(c(
          "TotalNtwkMiles", 'DmsLhMiles', "DmsDrayMiles", "IntlShipMiles",
          "CmapPsTR", "CmapPsRL", "RlDwlCode", "RlTrnfr"
        )),
        names_to = 'Attribute',
        values_to = "Value"
      ) %>%
    summarize(
        Sum = sum(Value, na.rm = TRUE),
        .by = c(all_of(group), Version, Attribute)
      ) %>%
    pivot_wider(names_from = Version, values_from = Sum, names_glue = "{Version}Sum") %>%
    mutate(
        Difference = NewSum - CurrentSum,
        PercentChange = round(Difference / (CurrentSum), 3),
        Year = year,
        Scenario = scen,
        QCvalue = case_when(
          Attribute %in% c("TotalNtwkMiles", "DmsLhMiles", "DmsDrayMiles", "IntlShipMiles") ~ PercentChange,
          TRUE ~ Difference
        )
      ) %>%
    pivot_wider(id_cols = c(Scenario, Year, all_of(group)), names_from = Attribute,
        values_from = QCvalue) %>%
      # pivot_longer(cols = all_of(c('CurrentSum','NewSum','Difference', 'PercentChange')),
      #   names_to = 'QCoperation',
      #   values_to = 'QCvalue') %>%
      # filter((QCoperation == 'PercentChange' & abs(QCvalue) > skLim) | 
      # (QCoperation == 'Difference') |
      # (QCoperation == 'CurrentSum') |
      # (QCoperation == 'NewSum')
      # ) %>%
      # # filter(abs(PercentDifference) > skLim) %>%
    select(all_of(names(
        qc_registry[["mode_path_miles"]]$outputs[[if (group == "Mode") "by_mode" else "by_log_node"]]$template
      )))
  }

  dwellcode_qc <- function(){
    qc <- bind_rows(
        Current = inCurrent,
        New = inNew,
        .id = "Version"
      ) %>%
      left_join(in_modePath, by = c("MinPath" = "Path")) %>%
      mutate(
        rail_interchange = case_when(
          is.na(RlDwlCode) ~ NA_character_,
          RlDwlCode == 0 ~ "No passthrough",
          RlDwlCode > 0 & RlDwlCode <= 1 ~ "Memphis",
          RlDwlCode > 1 & RlDwlCode <= 2 ~ "New Orleans",
          RlDwlCode > 2 & RlDwlCode <= 3 ~ "St Louis",
          RlDwlCode > 3 & RlDwlCode <= 4 ~ "Kansas City",
          TRUE ~ "No match"
        ),
        rail_interchange = if_else(
          !is.na(RlDwlCode) & !near(RlDwlCode, round(RlDwlCode)),
          paste0(rail_interchange, " (", format(RlDwlCode, trim = TRUE), ")"),
          rail_interchange
        )
      ) %>%
      filter(!is.na(rail_interchange)) %>%
      summarize(
          Count = n(), # count
          .by = c(Mode, Version, rail_interchange)
        ) %>%
      pivot_wider(names_from = Version, values_from = Count, names_glue = "{Version}Count") %>% 
      # what to do about mismatch if current or new dont have a value
      mutate(
          CurrentCount = coalesce(CurrentCount, 0),
          NewCount = coalesce(NewCount, 0),
          Difference = NewCount - CurrentCount,
          PercentChange = round(Difference / CurrentCount, 3),
          Year = year,
          Scenario = scen
        )
    qc
  }

  cmapcols_qc <- function(col){ #col = CmapPsRL or CmapPsTR
    current <- inCurrent %>%
      select(Origin, Destination, MinPath, all_of(col)) %>%
      rename(Path = MinPath, current = all_of(col)) %>%
      left_join(in_modePath, by = join_by(Path)) %>%
      summarize(count_current = sum(current),
                .by = c('Path', 'Mode')) %>%
      filter(count_current != 0)
    
    new <- inNew %>%
      select(Origin, Destination, MinPath, all_of(col))%>%
      rename(Path = MinPath, new = all_of(col)) %>%
      left_join(in_modePath, by = join_by(Path)) %>%
      filter(!is.na(new)) %>%
      summarize(count_new = sum(new),
                .by = c('Path', 'Mode')) %>%
      filter(count_new != 0)
  
    compare <- current %>%
      full_join(new, by = join_by(Path, Mode)) %>%
      mutate(
        count_current = coalesce(count_current, 0),
        count_new     = coalesce(count_new, 0),
        Difference = count_new - count_current,
        PercDiff = round(Difference / (count_current), 3),
        Year = year,
        Scenario = scen) %>%
      filter(Difference != 0)
    
    compare
  }

  return(list(
    by_mode = milescols_qc("Mode"),
    by_log_node = milescols_qc("LogNode"),
    RlDwlCode_sheet = dwellcode_qc(),
    CmapPsTR_sheet = cmapcols_qc("CmapPsTR"),
    CmapPsRL_sheet = cmapcols_qc("CmapPsRL")
  ))
}

mode_path_ports <- function(inCurrent, inNew, year = NA_real_, scen = NA_character_, 
                            EMPLOYMENT_UPDATE = NA_character_, skLim = NA_real_, in_ports){
  #' This function: compares current vs new; filters to keep any differences greater than skLim; exports as supplemental data tab.
  #' 
  #' Args:
  #'  inCurrent (data.frame): The data frame containing the current directory's file.
  #'  inNew (data.frame): The data frame containing the new directory's file.
  #'  year (numeric): The year associated with the skim output data. (as an optional argument depending on file type;NA_real_ if not applicable)
  #'  scen (character): The scenario associated with the skim output data. (as an optional argument depending on file type; NA_character_ if not applicable)
  #'  EMPLOYMENT_UPDATE (character): A flag indicating whether employment updates are expected ("yes") or not ("no"). (as an optional argument depending on file type; NA_character_ if not applicable)
  #'  skLim (numeric): The threshold for percent difference in mesozone skims to trigger a printout. (as an optional argument depending on file type; NA_real_ if not applicable)
  #'  in_ports (data.frame): The data frame containing the crosswalk information.
  #' 
  #' Returns:
  #'  qcOut (data.frame): The data frame containing the QC output.
 
    pivbybulkstatus <-function(df){
      output <- df %>% pivot_longer(cols=c('Port_NameB','Port_NameNB'), names_to='Bulk_Status', names_prefix='Port_Name', values_to='Port_Name')
      return(output)
    }

    qcOut <- bind_rows(
      Current = pivbybulkstatus(inCurrent),
      New = pivbybulkstatus(inNew),
      .id = "Version"
    ) %>% 
    mutate(
      Year = year,
      Scenario = scen
    ) %>%
    summarize(
      Count = n(),
      .by = c('Year','Scenario','Version','Port_Name','Bulk_Status')
    ) %>%
    pivot_wider(names_from = Version, values_from = Count, names_glue = "{Version}Count", values_fill = 0) %>%
    select(Year, Scenario, Port_Name, Bulk_Status, CurrentCount, NewCount)

  return(qcOut)
}

mode_path_airports <- function(inCurrent, inNew, year = NA_real_, scen = NA_character_, 
                            EMPLOYMENT_UPDATE = NA_character_, skLim = NA_real_){
 
  qcOut <- full_join(
      inCurrent,
      inNew,
      by = "index",
      suffix = c("_Current", "_New")) |> 
    mutate(
      Year = year,
      Scenario = scen,
      ChangeType = case_when(
        is.na(Production_zone_Current) ~ "AddedIndex",
        is.na(Production_zone_New) ~ "RemovedIndex",
        (Production_zone_Current != Production_zone_New |
          Consumption_zone_Current != Consumption_zone_New |
          FrAir_mesozone_Current != FrAir_mesozone_New |
          FrAirport_name_Current != FrAirport_name_New) ~ "IndexValuesChanged",
        TRUE ~ 'NoChange'))

  qcOut
}              

mode_path_skims <- function(inCurrent, inNew, year = NA_real_, scen = NA_character_, 
                            EMPLOYMENT_UPDATE = NA_character_, skLim = NA_real_, in_modePath, report, rel_path){
  #' This function: Checks cost49 and time49 ==0 in 2022 and !=0 other years; stops code if condition not met;
  #' Also compares current vs new cost and times by mode path; filter to keep only differences > skLim. (Filter used to be |1%|, now set to skLim)
  #' 
  #' Args:
  #'  inCurrent (data.frame): The data frame containing the current directory's file.
  #'  inNew (data.frame): The data frame containing the new directory's file.
  #'  year (numeric): The year associated with the skim output data. (as an optional argument depending on file type;NA_real_ if not applicable)
  #'  scen (character): The scenario associated with the skim output data. (as an optional argument depending on file type; NA_character_ if not applicable)
  #'  EMPLOYMENT_UPDATE (character): A flag indicating whether employment updates are expected ("yes") or not ("no"). (as an optional argument depending on file type; NA_character_ if not applicable)
  #'  skLim (numeric): The threshold for percent difference in mesozone skims to trigger a printout. (as an optional argument depending on file type; NA_real_ if not applicable)
  #'  in_modePath (data.frame): The data frame containing the crosswalk information.
  #'  report (character): The path to the report file where any errors or messages will be logged.
  #' 
  #' Returns:
  #'  qcOut (data.frame): The data frame containing the QC output.

  #Check for 0 in 2022 and not in other years
        ch140 <- inNew %>%
          select(origin, destination, time49, cost49) %>%
          filter(!is.na(time49) | !is.na(cost49))
        if((year < 2035) & (nrow(ch140) > 0)){
          print(head(ch140))
          printOut = "ERROR: Values for modepath 49, logistics  node 140 shouldn't be active, it's not 2035 yet!"
          cat(printOut, file =report,append=TRUE)
          stop()
          
        }else if((year >= 2035) & (nrow(ch140) == 0)){
          print(head(ch140))
          printOut = "ERROR: No values for modepath 49, logistics  node 140 should be active, it's after 2035!"
          cat(printOut, file =report,append=TRUE)
          printOut = paste("Year = ", year, "\n", sep = "")
          cat(printOut, file =report,append=TRUE)
          stop()
        }else{
          printOut = "No modepath skim issues with logistics node 140"
          cat(printOut, file =report,append=TRUE)
          cat("\n", file =report,append=TRUE)
        }
        
        #Format new input files
        #New Time
        T_New <- inNew %>%
          select(-(cost1:cost57)) %>%
          pivot_longer(cols = time1:time57, names_to = "timeMode", values_to = "time") %>%
          summarize(N_Time = sum(time, na.rm = TRUE),
                    .by = "timeMode") %>%
          mutate(Mode = str_split_i(timeMode, "time", 2))
        #New Cost
        C_New <- inNew %>%
          select(-(time1:time57)) %>%
          pivot_longer(cols = cost1:cost57, names_to = "costMode", values_to = "cost") %>%
          summarize(N_Cost = sum(cost, na.rm = TRUE),
                    .by = "costMode") %>%
          mutate(Mode = str_split_i(costMode, "cost", 2))
        
        #Join new data time and cost data
        T_inNew <- full_join(T_New, C_New, by = join_by(Mode))
        
        #Format current input files 
        #Current time
        T_Current <- inCurrent %>%
          select(-(cost1:cost57)) %>%
          pivot_longer(cols = time1:time57, names_to = "timeMode", values_to = "time") %>%
          summarize(C_Time = sum(time, na.rm = TRUE),
                    .by = "timeMode") %>%
          mutate(Mode = str_split_i(timeMode, "time", 2))
        #Current cost
        C_Current <- inCurrent %>%
          select(-(time1:time57)) %>%
          pivot_longer(cols = cost1:cost57, names_to = "costMode", values_to = "cost") %>%
          summarize(C_Cost = sum(cost, na.rm = TRUE),
                    .by = "costMode") %>%
          mutate(Mode = str_split_i(costMode, "cost", 2))
        
        #Join current data time and costs
        T_inCurrent <- full_join(T_Current, C_Current, by = join_by(Mode))
        
        #Join current and new time and costs
        qcOut <- full_join(T_inCurrent, T_inNew, by = join_by(Mode)) %>%
          mutate(diff_Time = N_Time - C_Time,                                   #Calculate time and cost differences
                 diff_Cost = N_Cost - C_Cost,
                 perc_Time = round(diff_Time/C_Time,3),                #Calculate time and cost percent differences
                 perc_Cost = round(diff_Cost/C_Cost,3),
                 Scenario = scen, Year = year) %>%                              #Flag year and scenario in dataframe
          ungroup() %>%
          filter((abs(perc_Cost) > skLim) | (abs(perc_Time) > skLim)) %>%         #Filter to keep any differences in data
          mutate(Path = as.numeric(Mode)) %>%
          select(-Mode) %>%
          left_join(in_modePath, by = c("Path")) %>%                            #Join mode path information for inclusion in export
          select(Scenario, Year, Mode, LogNode,
            C_Time, C_Cost, N_Time, N_Cost, perc_Time, perc_Cost)         #Select column names of target dataframe
        
  return(qcOut)
}

hh <- function(inCurrent, inNew, year = NA_real_, scen = NA_character_, 
                EMPLOYMENT_UPDATE = NA_character_, skLim = NA_real_, in_zones, rel_path){

  equal_check <- all.equal(inCurrent, inNew)

  if (!isTRUE(equal_check) && EMPLOYMENT_UPDATE == "no") {
    stop("Unexpected change detected in ", rel_path, " and EMPLOYMENT_UPDATE is set to 'no'.")
  }
  else if(!isTRUE(equal_check) && EMPLOYMENT_UPDATE == "yes"){
    qcOut <- bind_rows(
        Current = inCurrent,
        New = inNew,
        .id = "Version"
      ) |>
      left_join(in_zones, by = join_by(Zone17)) |>
      summarize(Sum = sum(HH, na.rm = TRUE), .by = c(Version, County)) |>
      pivot_wider(names_from = Version, values_from = Sum, names_glue = "{Version}Sum", values_fill = 0) |>
      mutate(Difference = NewSum - CurrentSum, PercentChange = round(Difference / CurrentSum, 3), Year = year) |>
      select(Year, County, CurrentSum, NewSum, Difference, PercentChange)

    return(qcOut)
  }
  else if(isTRUE(equal_check) && EMPLOYMENT_UPDATE == "yes"){
        message(paste0("No differences detected in ", rel_path, " and EMPLOYMENT_UPDATE is set to 'yes'."))
  }  
  else if(isTRUE(equal_check) && EMPLOYMENT_UPDATE == "no"){
        message(paste0("No differences detected in ", rel_path, " and EMPLOYMENT_UPDATE is set to 'no'."))
  }
}

emp_rankings <- function(inCurrent, inNew, year = NA_real_, scen = NA_character_, ZONE_UPDATE = NA_character_,
                        EMPLOYMENT_UPDATE = NA_character_, skLim = NA_real_, report, rel_path){
  # Check if new and old files are the same
  equal_check <- all.equal(inCurrent, inNew)

  if (!isTRUE(equal_check) && EMPLOYMENT_UPDATE == "no") {
    stop("Unexpected change detected in ", rel_path, " and EMPLOYMENT_UPDATE is set to 'no'.")
  }
  else if(!isTRUE(equal_check) && EMPLOYMENT_UPDATE == "yes"){
    qcOut <- bind_rows(
        Current = inCurrent,
        New = inNew,
        .id = "Version") |>
      pivot_longer(
        cols = -c(Version, COUNTY, MESOZONE),
        names_to = "RankVariable",
        values_to = "Rank") |>
      pivot_wider(
        names_from = Version,
        values_from = Rank,
        values_fill = 0) |>
      mutate(Difference = New - Current) |>
      pivot_wider(
        names_from = RankVariable,
        values_from = c(Current, New, Difference),
        names_glue = "{RankVariable}_{.value}",
        names_vary = "slowest"
      )     

    return(qcOut)
  }
  else if(isTRUE(equal_check) && EMPLOYMENT_UPDATE == "yes"){
    message(paste0("No differences detected in ", rel_path, " and EMPLOYMENT_UPDATE is set to 'yes'."))
  }  
  else if(isTRUE(equal_check) && EMPLOYMENT_UPDATE == "no"){
    message(paste0("No differences detected in ", rel_path, " and EMPLOYMENT_UPDATE is set to 'no'."))
  }
}

mesozone_centroids <- function(inCurrent, inNew, year = NA_real_, scen = NA_character_, ZONE_UPDATE = NA_character_,
                        skLim = NA_real_, report, rel_path){
  #' This function: compares current vs new; stop code if difference detected. These files are not expected to change with updates, so any difference is flagged as an error.
  #' These files are: zone centroids, mesozone centroids, mesozone GCD
    
    equal_check <- all.equal(inCurrent, inNew)

    if (!isTRUE(equal_check) && ZONE_UPDATE == "no") {
      message(paste0("ERROR: Unexpected change detected in", rel_path, "and ZONE_UPDATE is set to 'no'."))
      stop(paste("Unexpected change:", rel_path))
      }
    else if(!isTRUE(equal_check) && ZONE_UPDATE == "yes"){
      node_tbl <- bind_rows(
        inCurrent |>
          anti_join(inNew, by = "stop_zone") |>
          mutate(change_type = "removed"),
        inNew |>
          anti_join(inCurrent, by = "stop_zone") |>
          mutate(change_type = "added"))
      
      coordinate_tbl <- (bind_rows(
        Current = inCurrent,
        New = inNew,
        .id = "Version"
        ) |>
        pivot_wider(id_cols = stop_zone, names_from = Version,
          values_from = c(x_coord, y_coord), names_glue = "{Version}_{.value}") |>
        filter(if_all(c(Current_x_coord, Current_y_coord, New_x_coord, New_y_coord), ~ !is.na(.x))) |>
        mutate(LocationChange = st_distance(
          st_as_sf(pick(Current_x_coord, Current_y_coord), coords = c("Current_x_coord", "Current_y_coord"), crs = 26771),
          st_as_sf(pick(New_x_coord, New_y_coord), coords = c("New_x_coord", "New_y_coord"), crs = 26771),
          by_element = TRUE
          )) |>
        filter(LocationChange > units::set_units(5280, "ft")) |>
        mutate(
            change_type = as.numeric(units::set_units(LocationChange, "ft")),
            change_type = paste0(round(change_type, 1), " feet")
          )
        )

        qcOut <- bind_rows(node_tbl, coordinate_tbl) |>
          select(stop_zone, change_type) |>
          left_join(inCurrent |>
              transmute(
                stop_zone,
                current_x = x_coord,
                current_y = y_coord
              ), by = "stop_zone") |>
          left_join(inNew |>
              transmute(
                stop_zone,
                new_x = x_coord,
                new_y = y_coord
              ), by = "stop_zone") |>
          select(stop_zone, change_type, current_x, current_y, new_x, new_y)
        return(qcOut)
      }
      else if(isTRUE(equal_check) && ZONE_UPDATE == "yes"){
        message(paste0("No differences detected in ", rel_path, " and ZONE_UPDATE is set to 'yes'."))
      }  
      else if (isTRUE(equal_check) && ZONE_UPDATE == "no"){
        message(paste0("No differences detected in ", rel_path, " and ZONE_UPDATE is set to 'no'."))
      }
}

zone_centroids <- function(inCurrent, inNew, year = NA_real_, scen = NA_character_, ZONE_UPDATE = NA_character_,
                        skLim = NA_real_, report, rel_path){
  #' This function: compares current vs new; stop code if difference detected. These files are not expected to change with updates, so any difference is flagged as an error.
  #' These files are: zone centroids, mesozone centroids, mesozone GCD

    #Compare files and stop code if condition not met    
    equal_check <- all.equal(inCurrent, inNew)

    if (!isTRUE(equal_check) && ZONE_UPDATE == "no") {
      message(paste0("ERROR: Unexpected change detected in", rel_path, "and ZONE_UPDATE is set to 'no'."))
      stop(paste("Unexpected change:", rel_path))
      }
    else if(!isTRUE(equal_check) && ZONE_UPDATE == "yes") {
      node_tbl <- bind_rows(
        inCurrent |>
          anti_join(inNew, by = "stop_zone") |>
          mutate(change_type = "removed"),
        inNew |>
          anti_join(inCurrent, by = "stop_zone") |>
          mutate(change_type = "added"))
      
      coordinate_tbl <- (bind_rows(
        Current = inCurrent,
        New = inNew,
        .id = "Version"
        ) |>
        pivot_wider(id_cols = stop_zone, names_from = Version,
          values_from = c(x_coord, y_coord), names_glue = "{Version}_{.value}") |>
        filter(if_all(c(Current_x_coord, Current_y_coord, New_x_coord, New_y_coord), ~ !is.na(.x))) |>
        mutate(LocationChange = st_distance(
          st_as_sf(pick(Current_x_coord, Current_y_coord), coords = c("Current_x_coord", "Current_y_coord"), crs = 26771),
          st_as_sf(pick(New_x_coord, New_y_coord), coords = c("New_x_coord", "New_y_coord"), crs = 26771),
          by_element = TRUE
          )) |>
        filter(LocationChange > units::set_units(5280, "ft")) |>
        mutate(
            change_type = as.numeric(units::set_units(LocationChange, "ft")),
            change_type = paste0(round(change_type, 1), " feet")
          )
        )

        qcOut <- bind_rows(node_tbl, coordinate_tbl) |>
          select(stop_zone, change_type) |>
          left_join(inCurrent |>
              transmute(
                stop_zone,
                current_x = x_coord,
                current_y = y_coord
              ), by = "stop_zone") |>
          left_join(inNew |>
              transmute(
                stop_zone,
                new_x = x_coord,
                new_y = y_coord
              ), by = "stop_zone") |>
          select(stop_zone, change_type, current_x, current_y, new_x, new_y)
        return(qcOut)
      }
      else if(isTRUE(equal_check) && ZONE_UPDATE == "yes"){
        message(paste0("No differences detected in ", rel_path, " and ZONE_UPDATE is set to 'yes'."))
      }  
      else if (isTRUE(equal_check) && ZONE_UPDATE == "no"){
        message(paste0("No differences detected in ", rel_path, " and ZONE_UPDATE is set to 'no'."))
      }
}

gcd <- function(inCurrent, inNew, ZONE_UPDATE = NA_character_, rel_path) {  
  equal_check <- all.equal(inCurrent, inNew)

  if (!isTRUE(equal_check) && ZONE_UPDATE == "no"){
      message(paste0("ERROR: Unexpected change detected in ", rel_path, " and ZONE_UPDATE is set to 'no'."))
      stop(paste("Unexpected change:", rel_path))
    }
  else if(!isTRUE(equal_check) && ZONE_UPDATE == "yes"){
      # pivot longer so every column besides production zone and consumption zone is a row (these pairs will be the key)
      inCurrent_long <- inCurrent |>
        pivot_longer(cols = -c(Production_zone, Consumption_zone), names_to = "variable", values_to = "current_value")
      inNew_long <- inNew |>
        pivot_longer(cols = -c(Production_zone, Consumption_zone), names_to = "variable", values_to = "new_value")
      
      # compare current and new, if not equal, flag as change
      qcOut <- full_join(inCurrent_long, inNew_long, by = c("Production_zone", "Consumption_zone", "variable")) |>
        filter(is.na(current_value) != is.na(new_value) | (!is.na(current_value) & !is.na(new_value) & current_value != new_value)) |>
        select(Production_zone, Consumption_zone, variable, current_value, new_value) |>
        pivot_wider(id_cols = c(Production_zone, Consumption_zone), names_from = variable, 
          values_from = c(current_value, new_value), names_glue = "{.value}_{variable}") |>
        rename_with(~ str_replace_all(., "_value_", "_"))

      # return a table of changes with the column name, current values, new values
      return(qcOut)
    }
    else if(isTRUE(equal_check) && ZONE_UPDATE == "yes"){
      message(paste0("No differences detected in ", rel_path, " and ZONE_UPDATE is set to 'yes'."))
    }  
    else if(isTRUE(equal_check) && ZONE_UPDATE == "no"){
      message(paste0("No differences detected in ", rel_path, " and ZONE_UPDATE is set to 'no'."))
    }
}
  
### STATIC FILE QC FUNCTION ###

staticFile <- function(inCurrent, inNew, year = NA_real_, scen = NA_character_, 
                        EMPLOYMENT_UPDATE = NA_character_, skLim = NA_real_, report, rel_path){
  #' This function: compares current vs new; stop code if difference detected. These files are not expected to change with updates, so any difference is flagged as an error.
  #' These files are: zone centroids, mesozone centroids, mesozone GCD, mode path airports.
  #' 
  #' Args:
  #'  inCurrent (data.frame): The data frame containing the current directory's file.
  #'  inNew (data.frame): The data frame containing the new directory's file.
  #'  year (numeric): The year associated with the skim output data. (as an optional argument depending on file type;NA_real_ if not applicable)
  #'  scen (character): The scenario associated with the skim output data. (as an optional argument depending on file type; NA_character_ if not applicable)
  #'  EMPLOYMENT_UPDATE (character): A flag indicating whether employment updates are expected ("yes") or not ("no"). (as an optional argument depending on file type; NA_character_ if not applicable)
  #'  skLim (numeric): The threshold for percent difference in mesozone skims to trigger a printout. (as an optional argument depending on file type; NA_real_ if not applicable)
  #'  report (character): The path to the report file where any errors or messages will be logged.
  #'  rel_path (character): The relative path to the file being checked.
  #' 
  #' Returns:
  #'  qcOut (data.frame): The data frame containing the QC output.

  #Check static files not expected to change with update
    printOut = paste("Checking static file: ", rel_path, sep = "")
    cat(printOut, file =report,append=TRUE)
    cat("\n", file =report,append=TRUE)
    #Compare files and stop code if condition not met
    equ <- all.equal(inCurrent, inNew)
    if (!isTRUE(equ)) {
      printOut <- "uh oh! These files are not equal"
      cat(printOut, file = report, append = TRUE)
      cat("\n", file = report, append = TRUE)

      cat(paste(equ, collapse = "\n"), file = report, append = TRUE)
      cat("\n", file = report, append = TRUE)

      # stop(paste("Static file mismatch:", rel_path))
    }
  return()
}

#-- QC ROUTING FUNCTIONS

# Registry of QC functions, their associated accumulators, output sheets, and templates. 
# This registry is used to route the appropriate QC function based on the file type being processed.
qc_registry <- list(
  truck_ee = list(
    fn = truck_ee,
    file_pattern = "^cmap_data_truck_EE_poe",
    outputs = list(
      sheet = "EE",
      template = data.frame(
        Production_zone = integer(),
        Consumption_zone = integer(),
        C_poe2 = integer(),
        C_poe = integer(),
        N_poe2 = integer(),
        N_poe = integer(),
        CState = character(),
        NState = character(),
        CDirection = character(),
        NDirection = character(),
        CState2 = character(),
        NState2 = character(),
        CDirection2 = character(),
        NDirection2 = character()
      )
    )
  ),

  zone_employment = list(
    fn = zone_employment,
    file_pattern = "^cmap_data_zone_employment",
    outputs = list(
      sheet = "employment",
      arrange_by = c("County",'Year'),
      template = data.frame(
        Year = numeric(),
        County = character(),
        currentEmpSum = integer(),
        newEmpSum = integer(),
        Difference = integer(),
        Percent = numeric()
      )
    )
  ),

  emp_rankings = list(
    fn = emp_rankings,
    file_pattern = "^data_mesozone_emprankings",
    outputs = list(
      sheet = "emp_rankings",
      template = data.frame(
          COUNTY = numeric(),
          MESOZONE = numeric(),

          rank11_Current = numeric(),
          rank11_New = numeric(),
          rank11_Difference = numeric(),

          rank21_Current = numeric(),
          rank21_New = numeric(),
          rank21_Difference = numeric(),

          rank22_Current = numeric(),
          rank22_New = numeric(),
          rank22_Difference = numeric(),

          rank23_Current = numeric(),
          rank23_New = numeric(),
          rank23_Difference = numeric(),

          rank3133_Current = numeric(),
          rank3133_New = numeric(),
          rank3133_Difference = numeric(),

          rank42_Current = numeric(),
          rank42_New = numeric(),
          rank42_Difference = numeric(),

          rank4445_Current = numeric(),
          rank4445_New = numeric(),
          rank4445_Difference = numeric(),

          rank4849_Current = numeric(),
          rank4849_New = numeric(),
          rank4849_Difference = numeric(),

          rank51_Current = numeric(),
          rank51_New = numeric(),
          rank51_Difference = numeric(),

          rank52_Current = numeric(),
          rank52_New = numeric(),
          rank52_Difference = numeric(),

          rank53_Current = numeric(),
          rank53_New = numeric(),
          rank53_Difference = numeric(),

          rank54_Current = numeric(),
          rank54_New = numeric(),
          rank54_Difference = numeric(),

          rank55_Current = numeric(),
          rank55_New = numeric(),
          rank55_Difference = numeric(),

          rank56_Current = numeric(),
          rank56_New = numeric(),
          rank56_Difference = numeric(),

          rank61_Current = numeric(),
          rank61_New = numeric(),
          rank61_Difference = numeric(),

          rank62_Current = numeric(),
          rank62_New = numeric(),
          rank62_Difference = numeric(),

          rank71_Current = numeric(),
          rank71_New = numeric(),
          rank71_Difference = numeric(),

          rank72_Current = numeric(),
          rank72_New = numeric(),
          rank72_Difference = numeric(),

          rank81_Current = numeric(),
          rank81_New = numeric(),
          rank81_Difference = numeric(),

          rank92_Current = numeric(),
          rank92_New = numeric(),
          rank92_Difference = numeric(),

          rank99_Current = numeric(),
          rank99_New = numeric(),
          rank99_Difference = numeric()
      )
    )
  ),

  hh = list(
    fn = hh,
    file_pattern = "^data_hh",
    outputs = list(
      sheet = "hh",
      arrange_by = c("County",'Year'),      
      template = data.frame(
        Year = numeric(),
        County = character(),
        CurrentSum = numeric(),
        NewSum = numeric(),
        Difference = numeric(),
        PercentChange = numeric()
      )
    )
  ),

  zone_skims = list(
    fn = zone_skims,
    file_pattern = "^cmap_data_zone_skims",
    outputs = list(
      by_origin = list(
        sheet = "zn_Skim_byOriginCounty",
        arrange_by = c("OCounty",'Year'),
        template = data.frame(
          Year = numeric(),
          OCounty = character(),
          CPeak = numeric(),
          NPeak = numeric(),
          diff_Peak = numeric(),
          perc_Peak = numeric(),
          COffPeak = numeric(),
          NOffPeak = numeric(),
          diff_OffPeak = numeric(),
          perc_OffPeak = numeric(),
          CMiles = numeric(),
          NMiles= numeric(),
          diff_Mi = numeric(),
          perc_Mi = numeric(),
          flagPeaks = integer(),
          flagMi = integer()
        )
      ),
      by_destination = list(
        sheet = "zn_Skim_byDestinationCounty",
        arrange_by = c("DCounty",'Year'),
        template = data.frame(
          Year = numeric(),
          DCounty = character(),
          CPeak = numeric(),
          NPeak = numeric(),
          diff_Peak = numeric(),
          perc_Peak = numeric(),
          COffPeak = numeric(),
          NOffPeak = numeric(),
          diff_OffPeak = numeric(),
          perc_OffPeak = numeric(),
          CMiles = numeric(),
          NMiles= numeric(),
          diff_Mi = numeric(),
          perc_Mi = numeric(),
          flagPeaks = integer(),
          flagMi = integer()
        )
      )
    )
  ),

  mesozone_skims = list(
    fn = mesozone_skims,
    file_pattern = "^data_mesozone_skims",
    outputs = list(
      by_origin = list(
        sheet = "meso_skim_byOriginCounty",
        arrange_by = c("OCounty",'Year'),
        template = data.frame(
          Year = numeric(),
          OCounty = character(),
          currentTime = numeric(),
          newTime = numeric(), 
          Difference = numeric(),
          Percent = numeric()
        )
      ),
      by_destination = list(
        sheet = "meso_skim_byDestinationCounty",
        arrange_by = c("DCounty",'Year'),
        template = data.frame(
          Year = numeric(),
          DCounty = character(),
          currentTime = numeric(),
          newTime = numeric(),
          Difference = numeric(),
          Percent = numeric()
        )
      )
    )
  ),

  truck_ie = list(
    fn = truck_ie,
    file_pattern = "^cmap_data_truck_IE_poe",
    outputs = list(
      sheet = "IE",
      template = data.frame(
        Scenario = character(),
        Year = numeric(),
        Production_zone = integer(),
        Consumption_zone = integer(),
        C_poe = integer(),
        N_poe = integer(),
        CState = character(),
        NState = character(),
        CDirection = character(),
        NDirection = character()
      )
    )
  ),

  mode_path_miles = list(
    fn = mode_path_miles,
    file_pattern = "^data_modepath_miles",
    outputs = list(
      by_mode = list(
          sheet = "modeMi_byMode",
          arrange_by = c("Scenario", "Year", "Mode"),
          template = data.frame(
            Scenario = character(),
            Year = numeric(),
            Mode = character(),
            TotalNtwkMiles = numeric(),
            DmsLhMiles = numeric(),
            DmsDrayMiles = numeric(),
            IntlShipMiles = numeric()
          )
      ),
        by_log_node = list(
          sheet = "modeMi_byLogNode",
          arrange_by = c("Scenario", "Year", "LogNode"),
          template = data.frame(
            Scenario = character(),
            Year = numeric(),
            LogNode = numeric(),
            TotalNtwkMiles = numeric(),
            DmsLhMiles = numeric(),
            DmsDrayMiles = numeric(),
            IntlShipMiles = numeric()
          )
        ),
          RlDwlCode_sheet = list(
          sheet = "modeMi_RlDwlCode",
          arrange_by = "rail_interchange",
          template = data.frame(
            Scenario = character(),
            Year = numeric(),
            Mode = character(),
            rail_interchange = character(),
            CurrentCount = numeric(),
            NewCount = numeric(),
            Difference = numeric(),
            PercentChange = numeric()
          )
        ),
        CmapPsTR_sheet = list(
          sheet = "modeMi_CmapPsTR",
          arrange_by = c("Path", "Mode"),
          template = data.frame(
            Scenario = character(),
            Year = numeric(),
            Path = numeric(),
            Mode = character(),
            count_current = numeric(),
            count_new = numeric(),
            Difference = numeric(),
            PercDiff = numeric()
          )
        ),
        CmapPsRL_sheet = list(
          sheet = "modeMi_CmapPsRL",
          arrange_by = c("Path", "Mode"),
          template = data.frame(
            Scenario = character(),
            Year = numeric(),
            Path = numeric(),
            Mode = character(),
            count_current = numeric(),
            count_new = numeric(),
            Difference = numeric(),
            PercDiff = numeric()
          )
        )
    )
),

  mode_path_ports = list(
    fn = mode_path_ports,
    file_pattern = "^data_modepath_ports",
    outputs = list(
      sheet = "Port",
      template = data.frame(
        Scenario = character(),
        Year = numeric(),
        Port_Name = character(),
        Bulk_Status = character(),
        CurrentCount = numeric(),
        NewCount = numeric()
      )
    )
  ),

  mode_path_airports = list( 
    fn = mode_path_airports,
    file_pattern = "^data_modepath_airports",
    outputs = list(
      sheet = "Airport",
      arrange_by = "ChangeType",
      template = data.frame(
        Scenario = character(),        
        Year = numeric(),
        index = numeric(),
        ChangeType = character(),
        Production_zone_Current = numeric(),
        Production_zone_New = numeric(),
        Consumption_zone_Current = numeric(),
        Consumption_zone_New = numeric(),
        FrAir_mesozone_Current = numeric(),
        FrAir_mesozone_New = numeric(),
        FrAirport_name_Current = character(),
        FrAirport_name_New = character()
      )
    )
  ),

  mode_path_skims = list(
    fn = mode_path_skims,
    file_pattern = "^data_modepath_skims",
    outputs = list(
      sheet = "Skim",
      template = data.frame(
        Scenario = character(),
        Year = numeric(),
        Mode = character(),
        LogNode = numeric(),
        C_Time = numeric(),
        C_Cost = numeric(),
        N_Time = numeric(),
        N_Cost = numeric(),
        perc_Time = numeric(),
        perc_Cost = numeric()
      )
    )
  ),

  mesozone_centroids = list(
    fn = mesozone_centroids,
    file_pattern = "^data_mesozone_centroids",
    outputs = list(
      sheet = "Mesozone_Centroids",
      template = data.frame(
        stop_zone = integer(),
        change_type = character(),
        current_x = numeric(),
        current_y = numeric(),
        new_x = numeric(),
        new_y = numeric()
      )
    )
  ),

  zone_centroids = list(
    fn = zone_centroids,
    file_pattern = "^cmap_data_zone_centroids",
    outputs = list(
      sheet = "Zone_Centroids",
      template = data.frame(
        stop_zone = integer(),
        change_type = character(),
        current_x = numeric(),
        current_y = numeric(),
        new_x = numeric(),
        new_y = numeric()
      )
    )
  ),

  gcd = list(
    fn = gcd,
    file_pattern = "^data_mesozone_gcd",
    outputs = list(
      sheet = "GCD",
      template = data.frame(
        Production_zone = integer(),
        Consumption_zone = integer(),
        current_Production_lon = numeric(),
        new_Production_lon = numeric(),
        current_Production_lat = numeric(),
        new_Production_lat = numeric(),
        current_Consumption_lon = numeric(),
        new_Consumption_lon = numeric(),
        current_Consumption_lat = numeric(),
        new_Consumption_lat = numeric(),
        current_GCD = numeric(),
        new_GCD = numeric()
      )
    )
  ),

  staticFile = list(
    fn = staticFile,
    accumulator = NULL,
    sheet = NULL,
    template = NULL
  )
)

build_file_pairs <- function(newDir, currentDir, unmatched_path){
  #' This function builds a list of file pairs for comparison between the new and current skim output directories. 
  #' It identifies common files and creates a list with matches. 
  #' It logs any unmatched files as a .txt file to a specified path.
  #' 
  #' Note: In run_freight_QC.r, these arguments are pre-defined and then passed to the execution function.
  #' 
  #' Args: 
  #'  newDir (character): Path to the new directory containing files to compare.
  #'  currentDir (character): Path to the current directory containing files to compare.
  #'  unmatched_path (character): Path to the file where unmatched files will be logged.
  #' 
  #' Returns:
  #'  A list of lists, where each inner list contains the relative path (character), current file path (character), 
  #'  and new file path (character) for each matched file.

  n <- list.files(newDir, recursive = TRUE, full.names = FALSE, include.dirs = FALSE)
  c <- list.files(currentDir, recursive = TRUE, full.names = FALSE,include.dirs = FALSE)

  common <- sort(intersect(c, n))

  check_once_files <- c(
  "data_mesozone_centroids.csv",
  "data_mesozone_gcd.csv",
  "cmap_data_zone_centroids.csv"
  )

  check_once <- basename(common) %in% check_once_files
  common <- common[!check_once | !duplicated(basename(common))]

  unmatched_files <- setdiff(union(c,n),intersect(c,n))

  if (length(unmatched_files)>0){
    cat(
      paste0(unmatched_files, ", "),
      file = unmatched_path,
      append = TRUE
    )
  }

  pair_list <- lapply(common, function(rel_path){
      list(
        rp = rel_path,
        current = file.path(currentDir, rel_path),
        new = file.path(newDir, rel_path)
        )
      }
    )
  names(pair_list) <- common

  return(pair_list)
}

parse_file_name <- function(rel_path){
  #' This function parses the relative file path to extract file name, year, and scenario information.
  #' 
  #' Note: if year or scenario change from the strict current naming convention in file names, this function may need to be 
  #' updated to accommodate new regex patterns.
  #' 
  #' Args:
  #'  rel_path (character): The relative path to a file. (In the execution pipeline, this is the relative path from a matched pair of files 
  #'  from the new and current directories from pair_list.)
  #' 
  #' Returns:
  #'  A list containing the file name (character), year (numeric), and scenario (character). 
  #'  If the year or scenario cannot be parsed, they will be returned as NA.
  
  # updated regex for new directory format to extract both senario and year from folder names
  folder_metadata <- str_match(
    rel_path,
    "(?:^|[/\\\\])post_processing_(100|200)_(20\\d{2})(?:[/\\\\]|$)"
  )

  scen_match <- folder_metadata[, 2]
  year_match <- folder_metadata[, 3]
  file_name <- basename(rel_path)

  parsed_data <- list(
    file_name = file_name,
    year = if (is.na(year_match)) NA_real_ else as.numeric(year_match),
    scen = if (is.na(scen_match)) NA_character_ else scen_match
  )

  return(parsed_data)
}

route_file <- function(parsed_data){
  #' This function determines the appropriate QC function to route to based on the parsed file name.
  #' 
  #' File patterns are defined in qc_registry.
  #' 
  #' Args:
  #'  parsed_data (list): A list containing the parsed file name (character), year (numeric), and scenario (character).
  #' 
  #' Returns:
  #'  String indicating the type of QC function to route to. If no match is found, it defaults to NA_character_.
  
  file_name <- parsed_data$file_name

  matching_routes <- purrr::keep(
    qc_registry,
    function(entry) {
      !is.null(entry$file_pattern) && str_detect(file_name, entry$file_pattern)
    }
  )

  matches <- names(matching_routes)

  if (length(matches) > 1) {
    stop(
      "Multiple QC routes configured for file: ", file_name,
      " (", paste(matches, collapse = ", "), ")"
    )
  }

  if (length(matches) == 0) {
    return(NA_character_)
  }

  matches[[1]]
}

identify_function_routing <- function(parsed_data){
  #' This function determines the appropriate QC function to route to based on the parsed file name using the route_file function and
  #' the routing_list.
  #' 
  #' Args:
  #'  parsed_data (list): A list containing the parsed file name (character), year (numeric), and scenario (character).
  #' 
  #' Returns:
  #' The identified file type's list from qc_registry (containing the QC function, accumulator, sheet, and data.frame template.). 
  #' If no match is found for a file, it stops execution and returns an error message.
  
  kind <- route_file(parsed_data)

  if (length(kind) != 1 || is.na(kind) || !kind %in% names(qc_registry)) {
    stop("No QC route configured for file: ", parsed_data$file_name)
  }

  route <- qc_registry[[kind]]
  print(kind)
  return(route)
}

# Build the shared run context after the run script has loaded the crosswalks. 
# This is to centralize arguments in the routing/execution code so that arguments/dependencies in this are easier to keep track of and/or add.
new_qc_context <- function(current_name, new_name, EMPLOYMENT_UPDATE, ZONE_UPDATE,
                           skLim, in_POE, in_modePath, in_ports, in_zones,
                           in_lognodes, in_mesozones, report, unmatched) {
  list(
    current_name = current_name,
    new_name = new_name,
    EMPLOYMENT_UPDATE = EMPLOYMENT_UPDATE,
    ZONE_UPDATE = ZONE_UPDATE,
    skLim = skLim,
    in_POE = in_POE,
    in_modePath = in_modePath,
    in_ports = in_ports,
    in_zones = in_zones,
    in_lognodes = in_lognodes,
    in_mesozones = in_mesozones,
    report = report,
    unmatched = unmatched
  )
}

# helper function to be used within build_route arguments:
read_file_pair <- function(pair_list, rel_path){
  #' This function reads the current and new files for a given file pair from the specified relative path within the pair_list created in build_file_pairs().
  #' 
  #' Args:
  #'  pair_list (list): A list of lists, where each inner list contains the relative path (character), current file path (character), 
  #'  and new file path (character) for each matched file.
  #'  rel_path (character): The relative path to the file pair.
  #' 
  #' Returns:
  #' A list containing the full dataframes for the current file and the new file.
  
  pair_args <- list(
    inCurrent = data.table::fread(pair_list[[rel_path]]$current,
      data.table = FALSE,
      check.names = TRUE,
      na.strings = c("NA", ""),
      integer64 = "numeric"
    ),
    inNew = data.table::fread(pair_list[[rel_path]]$new,
      data.table = FALSE,
      check.names = TRUE,
      na.strings = c("NA", ""),
      integer64 = "numeric"
    )
  )
  return(pair_args)
}

build_route_arguments <- function(rel_path, parsed_data, route, pair_list, qc_context) {
  #' This function builds the arguments to be passed to the QC function based on the parsed file name, the routing information, and the available inputs.
  #' 
  #' Run-wide inputs are supplied through qc_context and only passed to QC
  #' functions that declare matching formal arguments.
  #' 
  #' Args:
  #'  rel_path (character): The relative path to the file pair.
  #'  parsed_data (list): A list containing the parsed file name (character), year (numeric), and scenario (character).
  #'  route (list): The identified file type's list from qc_registry, containing the QC function, accumulator, sheet, and template.
  #'  pair_list (list): A list of lists, where each inner list contains the relative path (character), current file path (character), 
  #'    and new file path (character) for each matched file.
  #'  qc_context (list): Run options, crosswalks, version labels, and report path.
  #' 
  #' Returns:
  #'  A list of arguments to be passed to the identified QC function, including the current and new dataframes, year, scenario, and any other relevant inputs.

  inputs <- read_file_pair(pair_list, rel_path)

  available <- c(
    list(
      year = parsed_data$year,
      scen = parsed_data$scen,
      rel_path = rel_path
    ),
    qc_context
  )

  fn_params <- names(formals(route$fn))

  args <- list()

  for (parameter in names(inputs)) {
    if (parameter %in% fn_params) {
      args[[parameter]] <- inputs[[parameter]]
    }
  }

  for (parameter in names(available)) {
    if (parameter %in% fn_params) {
      args[[parameter]] <- available[[parameter]]
    }
  }

  if (!all(c("inCurrent", "inNew") %in% names(args))) {
      stop("Missing required QC inputs for this file type")
  }

  print("ARGUMENTS:")
  print(names(args))
  return(args)
}

registry_outputs <- function(entry) {
  outputs <- entry$outputs

  if (is.null(outputs)) {
    return(list())
  }

  # Normalize a single-sheet output to the same shape as multi-sheet outputs.
  if (!is.null(outputs$sheet) && !is.null(outputs$template)) {
    return(list(result = outputs))
  }

  outputs
}

make_accumulators <- function() {
  accumulators <- list()

  for (entry in qc_registry) {
    outputs <- registry_outputs(entry)

    if (length(outputs) > 0) {
      for (output in outputs) {
        accumulators[[output$sheet]] <- output$template
      }
    } else if (!is.null(entry$sheet)) {
      accumulators[[entry$sheet]] <- entry$template
    }
  }

  accumulators
}

assemble_QC <- function(rel_path, pair_list, qc_context){
  #' This function assembles the QC function and its arguments for a given file pair based on the relative path, the pair list, and the available inputs. 
  #' 
  #' Run-wide inputs are supplied through qc_context and only passed to QC
  #' functions that declare matching formal arguments.
  #' 
  #' Args:
  #'  rel_path (character): The relative path to the file pair.
  #'  pair_list (list): A list of lists, where each inner list contains the relative path (character), current file path (character), and new file path (character) for each matched file.
  #'  qc_context (list): Run options, crosswalks, version labels, and report path.
  #' 
  #' Returns:
  #'  A data.frame result of the identified QC function for the given file pair

  print('assembling QC function and arguments for file pair')
  parsed_data <- parse_file_name(rel_path)
  route <- identify_function_routing(parsed_data)
  arguments <- build_route_arguments(
    rel_path, parsed_data, route, pair_list, qc_context
  )
  do.call(route$fn, arguments)
}

execution <- function(newDir, currentDir, qc_context, selection = 'ALL'){
  #' This function executes the QC process by building file pairs, routing to the appropriate QC functions, and accumulating results.
  #' 
  #' Args:
  #'  newDir (character): Path to the new directory containing files to compare.
  #'  currentDir (character): Path to the current directory containing files to compare.
  #'  qc_context (list): Run options, crosswalks, version labels, and report path.
  #'  selection (character): A character or character vector specifying which QC functions to run, if specified using the keys from the routing list. Defaults to 'ALL'.
  #' 
  #' Returns:
  #'  A list of data.frames containing the accumulated QC results for all matched files within both the new and current directories.
  
  print("executing...")

  if (is.null(qc_context$report) || is.null(qc_context$unmatched)) {
    stop("qc_context must include report and unmatched paths")
  }
  report <- qc_context$report
  unmatched <- qc_context$unmatched

  # is having unmatched here correct? make sure from exec function run
  pair_list <- build_file_pairs(newDir, currentDir, unmatched)
  
  if (!identical(selection, 'ALL')) { # code to allow for running for file types based on user selection
    valid_types <- names(qc_registry)
    invalid_types <- setdiff(selection, valid_types)

    if (length(invalid_types) > 0) {
      stop(
        "Unknown QC selection: ", paste(invalid_types, collapse = ", "),
        ". Valid selections are: ", paste(valid_types, collapse = ", ")
      )
    }

    keep <- vapply(
      pair_list,
      function(pair) {route_file(parse_file_name(pair$rp)) %in% selection},
      logical(1)
    )
    pair_list <- pair_list[keep]
  }

  sheets <- make_accumulators()
  result_chunks <- lapply(sheets, function(template) list())

  for (pair in pair_list) {
    print(paste("NOW PROCESSING:", pair$rp))
    cat(
      paste0("Processing: ", pair$rp, ", "),
      file = report,
      append = TRUE
    )

    res <- tryCatch(
      assemble_QC(
        rel_path = pair$rp,
        pair_list = pair_list,
        qc_context = qc_context
      ),
      error = function(e) {
        msg <- paste0("Error processing ", pair$rp, ": ", conditionMessage(e), "\n")
        cat(msg, file = report, append = TRUE)
        stop(e)
      }
    )

    if (is.null(res)) { # handling expected NULL returns from staticFile QC 
      next
    } 

    kind <- route_file(parse_file_name(pair$rp))
    route <- qc_registry[[kind]]

    outputs <- registry_outputs(route)

    if (length(outputs) > 0) {
      for (output_name in names(outputs)) {
        sheet_name <- outputs[[output_name]]$sheet
        output_result <- if (is.data.frame(res)) res else res[[output_name]]

        result_chunks[[sheet_name]][[length(result_chunks[[sheet_name]]) + 1L]] <-
          output_result
      }
    } else if (!is.null(route$sheet)) {
      sheet_name <- route$sheet
      result_chunks[[sheet_name]][[length(result_chunks[[sheet_name]]) + 1L]] <- res
    }

    print(paste("FINISHED PROCESSING:", pair$rp))
    cat("\n")
  }

  for (sheet_name in names(sheets)) {
  sheets[[sheet_name]] <- bind_rows(c(list(sheets[[sheet_name]]), result_chunks[[sheet_name]]))
  }

  for (entry in qc_registry) {
    for (output in registry_outputs(entry)) {
      if (is.null(output$arrange_by)) {next}

      sheet_name <- output$sheet
      sheets[[sheet_name]] <- arrange(sheets[[sheet_name]], !!!syms(output$arrange_by))
    }
  }

  print("finished running all files")

  return(sheets)
}

rename_version_columns <- function(df, current_name, new_name) {
  nm <- names(df)

  nm <- str_replace(
    nm, regex("^current_?", ignore_case = TRUE),
    paste0(current_name, "_")
  )
  nm <- str_replace(
    nm, regex("^new_?", ignore_case = TRUE),
    paste0(new_name, "_")
  )

  nm <- str_replace(nm, "^C(?:_|(?=[A-Z]))", paste0(current_name, "_"))
  nm <- str_replace(nm, "^N(?:_|(?=[A-Z]))", paste0(new_name, "_"))

  nm <- str_replace(nm, "_current_value$", paste0("_", current_name, "_value"))
  nm <- str_replace(nm, "_new_value$", paste0("_", new_name, "_value"))
  nm <- str_replace(nm, "^count_current$", paste0("count_", current_name))
  nm <- str_replace(nm, "^count_new$", paste0("count_", new_name))

  names(df) <- nm
  df
}
