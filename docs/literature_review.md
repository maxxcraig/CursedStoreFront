Summary:

Research on business failure is primarily about businesses (how long a firm or an establishment survives, and which traits predict closure). Cursed Storefronts is asking a different question which is how long do tenants survive at a given address, and which addresses lose said tenants again and again? Each of the below works ties to our project in varying capacities. Each is close to a part of what we do, but none keep a tenant by tenant history for each individual storefront. 

Restaurant failure studies:
1) Census Bureau, Business Dynamics Statistics (BDS). 

The BDS publishes yearly counts of estbalishment openings and closings, firm startups and shutdowns, and job creation and loss. It's build from the Census Bureau's Longitudinal Business Database, with yearly seres from 1978. It is the standard source for how often businesses open and close, but, it is released only as totals by industry, firm age, firm size, and area (metro, state, etc.), so it can't say which storefront a closure happened at. 

2) Parsa et al. 2005, "Why Restaurants Fail." 

They used 2438 health department permits from 1996 to 1999, the study counted any change of ownership at a location as a failure and found 26% of restaurants failed in their first year and about 60% within 3, with higher failure in zip codes with the most restaurants. They then did interviews with 40 owners. It is the closest academic precedent for our idea, since it defines failure as turnover at a location. It reports rates for the city as a whole over three years, while we keep each address's full history over five decades and rank the address themselves. 

3) Parsa et al. 2011, "Why Restaurants Fail? Part II." 

This is a survival analysis (Kaplan-Meier and Cox regression) of 3,128 restaurants in Cobb County, Georgia, from 1982 to 2007. They found that location, chain affiliation, and size all impact how long a restaurant lasts. Mean time to closure ranged from about 66-114 months dependent on the zip code. This supports the premise we have that place matters. But "location" here is a zip code with hundreds of restaurants instead of the more granular setup we have going on here where we measure it at the level of a single storefront. 

4) Luo and Stark 2014, "Only the Bad Die Young." 

This was a preprint from the Bureau of Labour Statistics establishment records for eight western states from 1992 to 2011. It found that roughly 17% of independent full service restaurants close in their first year, compared with 19% of other service startups, which contradicts the popular claim that 90% fail. It follows the establishment, but not the place. 

5) Bureau of Labour Statistics, Business Employment Dynamics: Establishment Age and Survival

BLS follows each year's cohort of new establishments from the Quarterly Census of Employment and Wages to measure how many are still operating in later years, by industry and by state. For example, 34.7% of establishments born in 2013 were still operating in 2023. These survival curves are the benchmark for any claim that one address loses tenants "unusually" fast. Like the BDS, they stop at the state level. 

6) New York City Storefront Registry (Local Law 157 of 2019) 

NYC requires owners of ground and floor 2 storefronts every year to report every year whether the storefront was vacant, and the Department of Finance then publishes the filings in an open dataset "Storefronts Reported Vacant or Not". Of everything here, it is our closest unit of analysis, since each row is one storefront, but it records a yearly vacant or not snapshot dealt by landlords beginning in 2019. It doesn't say which business occupied a space or how long each lasted, which is what we are hoping to rebuild here. 



What we are adding through this project is a per address history of who occupied a storefront and when. The survival studies follow businesses and roll location up to a zipcode or a state. The national stats only publish totals. The registries show whether a space is vacant now but not who came before. What we are doing here is rebuilding the tenant sequence for about 380k San Diego commercial addresses from CSD tax records, which helps us answer the question for small business owners "does this storefront keep failing?" more easily answerable. The database also enforces that two businesses can't occuy one storefront at the same time (an exclusion on date ranges rejects any overlapping occupance instead of leaving the rule to application code or cleaning scripts). The curse score then turns each address history into a single ranking that weighs recent closures against how long tenants usually last there. 

References:
Luo, T., & Stark, P. B. (2014). Only the bad die young: Restaurant mortality in the Western US. arXiv preprint arXiv:1410.8603. https://doi.org/10.48550/arXiv.1410.8603
Parsa, H. G., Self, J. T., Njite, D., & King, T. (2005). Why restaurants fail. Cornell Hotel and Restaurant Administration Quarterly, 46(3), 304–322. https://doi.org/10.1177/0010880405275598
Parsa, H. G., Self, J., Sydnor-Busso, S., & Yoon, H. J. (2011). Why restaurants fail? Part II: The impact of affiliation, location, and size on restaurant failures: Results from a survival analysis. Journal of Foodservice Business Research, 14(4), 360–379. https://doi.org/10.1080/15378020.2011.625824
Sedov, D. (2022). Restaurant closures during the COVID-19 pandemic: A descriptive analysis. Economics Letters, 213, 110380. https://doi.org/10.1016/j.econlet.2022.110380
New York City Department of Finance. Storefront registration requirement (Local Law 157 of 2019, amended 2022). https://www.nyc.gov/site/finance/property/storefront-registry-requirement.page (accessed 2026-12-08). Dataset: Storefronts Reported Vacant or Not, https://catalog.data.gov/dataset/storefronts-reported-vacant-or-not-filing-year-2020-2021
U.S. Bureau of Labor Statistics. Business Employment Dynamics: Establishment age and survival data. https://www.bls.gov/bdm/bdmage.htm (accessed 2026-12-08). See also: 34.7 percent of business establishments born in 2013 were still operating in 2023, The Economics Daily, 2024. https://www.bls.gov/opub/ted/2024/34-7-percent-of-business-establishments-born-in-2013-were-still-operating-in-2023.htm
U.S. Census Bureau. Business Dynamics Statistics (BDS): About this program. https://www.census.gov/programs-surveys/bds/about.html