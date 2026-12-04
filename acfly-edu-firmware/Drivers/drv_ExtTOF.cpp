#include "Basic.hpp"
#include "drv_ExtTOF.hpp"
#include "drv_ExtIIC.hpp"
#include "SensorsBackend.hpp"
#include "MeasurementSystem.hpp"
#include "Commulink.hpp"
#include "IICConfig.hpp"


#include "vl53l1_api.h"
#include "vl53l1_types.h"

#define VL53L1X_ADDR 		0x29
#define VL53L1X_ID			0xEACC
#define ExtVL53L1x_SensorInd  14

#include "vl53l0x_api.h"
#include "vl53l0x_platform.h"

#define VL53L0X_ADDR 		0x29
#define VL53L0X_ID			0xEEAA
#define DEMO_DEVICE_MODE    VL53L0X_DEVICEMODE_SINGLE_RANGING   /* 单次测量模式 */
//#define DEMO_DEVICE_MODE    VL53L0X_DEVICEMODE_CONTINUOUS_RANGING   /* 连续测量模式 */
#define DEMO_BUDGET_TIME    (20*1000)                           	/* 测量时间 */
#define ExtVL53L0x_SensorInd  14

Static_AXIDMABuf uint8_t tx_buf[12];
__attribute__ ((aligned (4))) Static_AXIDMABuf uint8_t rx_buf[32];

static VL53L0X_DEV l0_dev;
static VL53L1_Dev_t l1_dev;
static uint32_t sensor_key = 0;

static void VL53L0x_Init(void) {
	int status ;
	
	/*设置vl53l0x 参数*/
	uint8_t vhvsettings;
    uint8_t phasecal;
    uint32_t refspadcount;
    uint8_t isaperturespads;
    
	status = VL53L0X_DataInit(l0_dev);
	status = VL53L0X_StaticInit(l0_dev);

	 /* 参考校准 */
    VL53L0X_PerformRefCalibration(l0_dev, &vhvsettings, &phasecal);
    /* 参考Spad管理 */
    VL53L0X_PerformRefSpadManagement(l0_dev, &refspadcount, &isaperturespads);
	
//	status = VL53L0X_SetLimitCheckValue(l0_dev,VL53L0X_CHECKENABLE_SIGNAL_RATE_FINAL_RANGE,(FixPoint1616_t)(0.1*65536)); //返回信号大小的测量值
//	status = VL53L0X_SetLimitCheckValue(l0_dev,VL53L0X_CHECKENABLE_SIGMA_FINAL_RANGE,(FixPoint1616_t)(60*65536));  //参考和返回SPAD阵列之间的时差
//	status = VL53L0X_SetMeasurementTimingBudgetMicroSeconds(l0_dev,33000);
//	status = VL53L0X_SetVcselPulsePeriod(l0_dev,VL53L0X_VCSEL_PERIOD_PRE_RANGE, 18);  //设定VCSEL脉冲周期
//	status = VL53L0X_SetVcselPulsePeriod(l0_dev,VL53L0X_VCSEL_PERIOD_FINAL_RANGE, 14);  //设定VCSEL脉冲周期范围
	
	/* 设置设备模式 */
    VL53L0X_SetDeviceMode(l0_dev, DEMO_DEVICE_MODE);
	VL53L0X_SetMeasurementTimingBudgetMicroSeconds(l0_dev, DEMO_BUDGET_TIME);
}

static void Ext_VL53L0x_Server(void* pvParameters)
{
    static uint16_t range_last = 0;
    int status ;
    uint8_t isDataReady = 0;
	uint16_t res = 0;
	VL53L0X_RangingMeasurementData_t data;
	
	VL53L0x_Init();

    //注册传感器
    sensor_key = PositionSensorRegister( ExtVL53L0x_SensorInd , \
                                         "VL53L0x_Ext" ,\
                                         Position_Sensor_Type_RangePositioning , \
                                         Position_Sensor_DataType_s_z , \
                                         Position_Sensor_frame_ENU , \
                                         0.05 , //延时
                                         0 ,	//xy信任度
                                         0 //z信任度
                                       ) ;

    if(sensor_key==0)
        return ;

ExtVL53L1xDetected:
    while(1)
    {
		status = VL53L0X_StartMeasurement(l0_dev);
		
		if(status != VL53L0X_ERROR_NONE) {
			VL53L0x_Init();
			continue;
		}

		do{
			status = VL53L0X_GetMeasurementDataReady(l0_dev, &isDataReady);
			os_delay(0.05);
		}while(isDataReady != 1);
		
		/* 清除中断标志 */
        status = VL53L0X_ClearInterruptMask(l0_dev, 0);
		
		/* 获取测量值 */
		status = VL53L0X_GetRangingMeasurementData(l0_dev, &data);
		
		if(status == VL53L0X_ERROR_NONE) {
			range_last = data.RangeMilliMeter * 0.1f;	/*单位cm*/

			vector3<double> position;
			position.z = range_last;
			//获取倾角
			Quaternion quat;
			get_Airframe_quat( &quat );
			double lean_cosin = quat.get_lean_angle_cosin();
			//更新
			position.z *= lean_cosin;

			PositionSensorUpdatePosition( ExtVL53L0x_SensorInd,sensor_key, position, false );
		}
    }

}

static void Ext_VL53L1x_Server(void* pvParameters)
{
    static uint16_t range_last = 0;
    uint16_t res=0;
    int status ;
    uint8_t isDataReady = 0;
    VL53L1_RangingMeasurementData_t rangingData;

    l1_dev.I2cDevAddr=0x29;//默认地址
    l1_dev.comms_type=1;//默认通信模式
    l1_dev.comms_speed_khz = 100;//通信速率（可到400hz）

    VL53L1_RdWord(&l1_dev, 0x010F, &res);
    if(res != VL53L1X_ID)
    {
        return;
    }

    /*设置vl53l1x 参数*/
    status = VL53L1_WaitDeviceBooted(&l1_dev);
    status = VL53L1_DataInit(&l1_dev);
    status = VL53L1_StaticInit(&l1_dev);
    status = VL53L1_SetDistanceMode(&l1_dev, VL53L1_DISTANCEMODE_LONG);
    status = VL53L1_SetMeasurementTimingBudgetMicroSeconds(&l1_dev, 45000);
    status = VL53L1_SetInterMeasurementPeriodMilliSeconds(&l1_dev, 50);
    status = VL53L1_StopMeasurement(&l1_dev);
    status = VL53L1_StartMeasurement(&l1_dev);
//  /*设置vl53l1x 参数*/

    //注册传感器
    sensor_key = PositionSensorRegister( ExtVL53L1x_SensorInd , \
                                         "VL53L1x_Ext" ,\
                                         Position_Sensor_Type_RangePositioning , \
                                         Position_Sensor_DataType_s_z , \
                                         Position_Sensor_frame_ENU , \
                                         0.05 , //延时
                                         0 ,	//xy信任度
                                         0 //z信任度
                                       ) ;

    if(sensor_key==0)
        return ;

ExtVL53L1xDetected:
    while(1)
    {
        os_delay(0.042);
        VL53L1_RdWord(&l1_dev, 0x010F, &res);
        if(res != VL53L1X_ID)
        {
            PositionSensorUnRegister(ExtVL53L1x_SensorInd,sensor_key);
            return;
        }

        status = VL53L1_GetMeasurementDataReady(&l1_dev, &isDataReady);
        if(isDataReady)
        {
            status = VL53L1_GetRangingMeasurementData(&l1_dev, &rangingData);
            if(status==0)
            {
                range_last = rangingData.RangeMilliMeter * 0.1f;	/*单位cm*/

                vector3<double> position;
                position.z = range_last;
                //获取倾角
                Quaternion quat;
                get_Airframe_quat( &quat );
                double lean_cosin = quat.get_lean_angle_cosin();
                //更新
                position.z *= lean_cosin;

                PositionSensorUpdatePosition( ExtVL53L1x_SensorInd,sensor_key, position, false );
            }
            status = VL53L1_ClearInterruptAndStartMeasurement(&l1_dev);
        }
    }

}

struct External_ExtTOF
{

    //iic地址
    unsigned char device_address;

    //ID寄存器地址
    uint16_t ID_address;

    //ID
    uint16_t ID;

    //传感器服务函数
    void (*server)(void* pvParameters);
};

static const External_ExtTOF External_ExtTOFs[] =
{
    /*  iic地址       , ID 地址 ,  ID   ,  传感器服务函数 */
    {VL53L1X_ADDR,   0x010F,    0xEACC, Ext_VL53L1x_Server}
};


static const uint8_t Supported_External_TOF_Count = sizeof( External_ExtTOFs ) / sizeof( External_ExtTOF );



static void ExtTOF_Server(void* pvParameters)
{
    uint16_t res = 0;

ScanExtTOF:
    while(1)
    {
		os_delay( 0.5 );
		
		/* VL53L1 检测 */
        for(int8_t i=0; i<Supported_External_TOF_Count; i++)
        {
            const External_ExtTOF* ext_tof = &External_ExtTOFs[i];

            tx_buf[0] = ext_tof->ID_address >> 8;
            tx_buf[1] = ext_tof->ID_address  &0x00FF;
            ExtIIC_SendReceiveAddr7(ext_tof->device_address, tx_buf, 2, rx_buf, 2);
            res = ((uint16_t)rx_buf[0]<<8) + (uint16_t)rx_buf[1];

            if(res != ext_tof->ID)
            {
                continue;
            }


            //识别成功
            //进入服务函数
            ext_tof->server(pvParameters);
        }
		
		/* VL53L0 检测 */
		VL53L0X_RdWord(l0_dev, VL53L0X_REG_IDENTIFICATION_MODEL_ID, &res);
		if(res != VL53L0X_ID)
		{
			continue;
		} 
		else 
		{
			//识别成功
            //进入服务函数
            Ext_VL53L0x_Server(pvParameters);
		}
    }

}


static bool ExtTOF_DriverInit()
{
    return true;
}
static bool ExtTOF_DriverRun()
{
    xTaskCreate( ExtTOF_Server, "ExtTOF", 1000, NULL, SysPriority_ExtSensor, NULL);
    return true;
}

void init_drv_ExtTOF()
{
    xTaskCreate( ExtTOF_Server, "ExtTOF", 2048, NULL, SysPriority_ExtSensor, NULL);
//	I2CFunc_Register( 53, ExtTOF_DriverInit, VL53L1x_DriverRun );
}

